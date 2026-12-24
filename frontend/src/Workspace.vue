<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, shallowRef, watch } from 'vue'
import { api, ApiError, errorMessage, type Note, type NoteSummary, type Notebook, type Scope, type Sort, type TrashEntry, type User } from './api'
import DialogShell from './DialogShell.vue'
import ChangePasswordDialog from './ChangePasswordDialog.vue'
import ImportDialog from './ImportDialog.vue'
import MarkdownEditor from './MarkdownEditor.vue'
import NotePasswordDialog from './NotePasswordDialog.vue'
import NotebookTree from './NotebookTree.vue'
import SettingsDialog from './SettingsDialog.vue'
import { useNoteSearch } from './useNoteSearch'

defineProps<{ user: User; version: string }>()
const emit = defineEmits<{ signedOut: []; sessionExpired: [] }>()
const {
  input: searchInput, query: searchQuery, results: searchResults, hasMore: searchHasMore,
  skipped: searchSkipped, pending: searching, error: searchError, unavailable: searchUnavailable,
  submit: submitQuery, refresh: refreshSearch, more: moreSearch, clear: clearSearch, rebuild: rebuildSearch,
} = useNoteSearch(() => emit('sessionExpired'))
const searchField = ref<HTMLInputElement>()
const online = ref(navigator.onLine)

type Task = () => Promise<void>
type Option = { value: string; label: string }
type Command = {
  title: string
  name?: { label: string; value: string }
  destination?: { label: string; choices: Option[]; value: string }
  warning?: string
  confirm?: string
  preservesDraft?: boolean
  run: (name: string, destination: string) => Promise<void>
}
type Menu = { title: string; options: { label: string; run: () => void; danger?: boolean }[] }

const tree = ref<Notebook[]>([])
const expanded = ref(new Set<string>())
const scope = ref<Scope>({ kind: 'all' })
const sort = ref<Sort>('updated_at')
const notes = ref<NoteSummary[]>([])
const trashItems = ref<TrashEntry[]>([])
const note = shallowRef<Note | null>(null)
const protection = shallowRef<{ noteId: string; unlock: string }>()
const unlockExpired = ref(false)
const unlockInput = ref<HTMLInputElement>()
const unlockError = ref('')
const passwordDialog = shallowRef<{ id: string; mode: 'enable' | 'disable' } | null>(null)
const passwordError = ref('')
const editor = ref<InstanceType<typeof MarkdownEditor>>()
const editorKey = ref(0)
const ready = ref(false)
const dirty = ref(false)
const editingTitle = ref(false)
const titleDraft = ref('')
const titleInput = ref<HTMLInputElement>()
const titleButton = ref<HTMLButtonElement>()
const focusOnReady = ref(false)
const busy = ref<'command' | 'save' | null>(null)
const initialized = ref(false)
const pane = ref<'tree' | 'list' | 'editor'>('tree')
const error = ref('')
const notice = ref('')
const settingsOpen = ref(false)
const loginPasswordOpen = ref(false)
const loginPasswordError = ref('')
const importOpen = ref(false)
const needsIndexRepair = ref(false)
const saveState = ref<'idle' | 'saving' | 'failed' | 'conflict'>('idle')
const menu = shallowRef<Menu | null>(null)
const command = shallowRef<Command | null>(null)
const commandName = ref('')
const commandDestination = ref('')
const pending = shallowRef<Task | null>(null)
const uploading = ref(false)
const idleDelay = 1100
const maximumDelay = 4500
let saveTimer: ReturnType<typeof setTimeout> | undefined
let firstEdit: number | undefined
let lastEdit: number | undefined
let saveJob: Promise<void> | undefined
let closed = false

function flatten(books: Notebook[], prefix = ''): { book: Notebook; label: string }[] {
  return books.flatMap(book => {
    const label = prefix ? prefix + ' / ' + book.name : book.name
    return [{ book, label }, ...flatten(book.children, label)]
  })
}

const flat = computed(() => flatten(tree.value))
const bookOptions = computed(() => flat.value.map(({ book, label }) => ({ value: book.id, label })))
const rootOption = { value: '', label: '根目录' }
const currentBookId = computed(() => scope.value.kind === 'notebook' ? scope.value.id : undefined)
const currentBook = computed(() => flat.value.find(({ book }) => book.id === currentBookId.value)?.book)
const virtualViews = [
  { kind: 'all', label: '全部笔记', icon: 'list-mark' },
  { kind: 'recent', label: '最近编辑', icon: 'clock-mark' },
  { kind: 'favorites', label: '我的收藏', icon: 'star-mark' },
  { kind: 'trash', label: '回收站', icon: 'trash-mark' },
] as const
const scopeTitle = computed(() => currentBook.value?.name ??
  virtualViews.find(view => view.kind === scope.value.kind)?.label ?? '全部笔记')
const showTrash = computed(() => scope.value.kind === 'trash' && !searchQuery.value)
const noteBookLabel = computed(() => flat.value.find(({ book }) => book.id === note.value?.notebook_id)?.label)
const visibleNotes = computed(() => searchQuery.value ? searchResults.value : notes.value)
const noteLocked = computed(() => note.value?.encrypted && (!protection.value || unlockExpired.value))
watch(unlockInput, input => input?.focus({ preventScroll: true }), { flush: 'post' })
const searchLocation = computed(() => new Map(searchResults.value.map(result =>
  [result.id, result.notebook_path.replace(/^notebooks\//, '').split('/').join(' / ')])))
const saveLabel = computed(() => {
  if (uploading.value) return '上传附件中'
  if (saveState.value === 'saving') return '保存中'
  if (saveState.value === 'conflict') return '编辑冲突'
  if (saveState.value === 'failed') return '保存失败'
  if (dirty.value && !online.value) return '离线待保存'
  return dirty.value ? '未保存' : '已保存'
})
const dateFormat = new Intl.DateTimeFormat('zh-CN', {
  month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit',
})

function writeRoute() {
  const query = new URLSearchParams()
  if (scope.value.kind === 'notebook') query.set('notebook', scope.value.id)
  if (scope.value.kind !== 'all' && scope.value.kind !== 'notebook') query.set('view', scope.value.kind)
  if (note.value) query.set('note', note.value.id)
  if (sort.value !== 'updated_at') query.set('sort', sort.value)
  history.replaceState(null, '', query.size ? '/?' + query : '/')
}

function selectEditor(selected: Note | null, focus = false) {
  closeUnlock()
  unlockExpired.value = false
  unlockError.value = ''
  passwordDialog.value = null
  resetSaveClock()
  editingTitle.value = false
  note.value = selected
  ready.value = false
  dirty.value = false
  saveState.value = 'idle'
  focusOnReady.value = focus
  editorKey.value++
}

function closeUnlock() {
  const current = protection.value
  protection.value = undefined
  if (current) void api.closeUnlock(current.noteId, current.unlock).catch(() => {})
}

function editorReady() {
  ready.value = true
  if (focusOnReady.value) editor.value?.focus()
}

function reveal(id?: string) {
  let active = flat.value.find(({ book }) => book.id === id)?.book
  while (active) {
    expanded.value.add(active.id)
    const parent = active.parent_id
    active = flat.value.find(({ book }) => book.id === parent)?.book
  }
}

async function loadView(next: Scope, preferred?: string, focus = false, initialTree?: Notebook[]) {
  const notebooks = initialTree ?? await api.notebooks()
  let rows: NoteSummary[] = []
  if (next.kind === 'trash') trashItems.value = await api.trash()
  else rows = await api.notes(next, sort.value)
  const selected = preferred && rows.some(row => row.id === preferred) ? await api.note(preferred) : null
  scope.value = next
  tree.value = notebooks
  notes.value = rows
  reveal(next.kind === 'notebook' ? next.id : undefined)
  selectEditor(selected, focus)
  pane.value = selected ? 'editor' : 'list'
  writeRoute()
  refreshSearch()
}

async function init() {
  await run(async () => {
    tree.value = await api.notebooks()
    const query = new URLSearchParams(location.search)
    const bookId = query.get('notebook')
    const requestedSort = query.get('sort')
    if (requestedSort === 'title' || requestedSort === 'created_at') sort.value = requestedSort
    const next: Scope = bookId && flat.value.some(({ book }) => book.id === bookId)
      ? { kind: 'notebook', id: bookId }
      : { kind: virtualViews.find(view => view.kind === query.get('view'))?.kind ?? 'all' }
    // Open the list even when a bookmarked note can no longer be loaded.
    const preferred = query.get('note')
    await loadView(next, undefined, false, tree.value)
    initialized.value = true
    if (preferred && notes.value.some(row => row.id === preferred)) await openNote(preferred)
    else if (!bookId && !query.has('view')) pane.value = 'tree'
  })
}

async function run(task: Task, kind: 'command' | 'save' = 'command') {
  if (busy.value) return
  error.value = ''
  notice.value = ''
  needsIndexRepair.value = false
  busy.value = kind
  try {
    await task()
  } catch (cause) {
    reportError(cause)
  } finally {
    busy.value = null
    scheduleSave()
  }
}

function reportError(cause: unknown) {
  if (cause instanceof ApiError && cause.code === 'note_locked' && note.value?.encrypted) {
    unlockExpired.value = true
  }
  if (cause instanceof ApiError && (cause.status === 401 || cause.status === 403)) {
    emit('sessionExpired')
  } else {
    needsIndexRepair.value = cause instanceof ApiError && cause.code === 'search_index_unavailable'
    error.value = needsIndexRepair.value && saveState.value === 'failed'
      ? '检索索引待恢复。正文可能已经写入，当前编辑内容仍保留。'
      : errorMessage(cause)
  }
}

function repairIndex() {
  void run(async () => {
    await api.rebuildSearch()
    const current = note.value
    if (current && !current.encrypted && hasDraft()) {
      const latest = await api.note(current.id)
      if (typeof latest.content === 'string' && editor.value?.draft()?.content === latest.content) {
        note.value = latest
        editor.value?.saved(latest.content)
        saveState.value = 'idle'
      } else if (latest.revision !== current.revision) {
        saveState.value = 'conflict'
        error.value = '索引已重建。服务器版本有更新，当前编辑内容仍保留。'
      }
    }
    if (scope.value.kind !== 'trash') notes.value = await api.notes(scope.value, sort.value)
    refreshSearch()
  })
}

function hasDraft() {
  return editor.value?.draft()?.dirty ?? dirty.value
}

function transition(task: Task) {
  if (busy.value || uploading.value) return
  if (saveJob) {
    void run(async () => {
      try {
        await saveJob
      } catch (cause) {
        reportError(cause)
        if (cause instanceof ApiError && (cause.status === 401 || cause.status === 403)) return
      }
      if (hasDraft()) confirmTransition(task)
      else await task()
    })
  } else if (hasDraft()) {
    confirmTransition(task)
  } else {
    void run(task)
  }
}

function confirmTransition(task: Task) {
  cancelSaveTimer()
  pending.value = task
}

function cancelTransition() {
  pending.value = null
  scheduleSave()
}

async function continueTransition(save: boolean) {
  const task = pending.value
  pending.value = null
  if (!task) return
  await run(async () => {
    if (save) await saveAll()
    await task()
  })
}

function cancelSaveTimer() {
  clearTimeout(saveTimer)
  saveTimer = undefined
}

function resetSaveClock() {
  cancelSaveTimer()
  firstEdit = undefined
  lastEdit = undefined
}

function scheduleSave() {
  cancelSaveTimer()
  if (closed || !online.value || !ready.value || !dirty.value || busy.value || uploading.value ||
      pending.value || saveJob || saveState.value !== 'idle') return

  const now = performance.now()
  firstEdit ??= now
  lastEdit ??= now
  const due = Math.min(firstEdit + maximumDelay, lastEdit + idleDelay)
  saveTimer = setTimeout(() => {
    saveTimer = undefined
    void saveCurrent().catch(reportError)
  }, Math.max(0, due - now))
}

function onEditorChange(value: boolean) {
  dirty.value = value
  if (value) {
    lastEdit = performance.now()
    firstEdit ??= lastEdit
    scheduleSave()
  } else {
    resetSaveClock()
  }
}

function onUpload(active: boolean) {
  uploading.value = active
  scheduleSave()
}

async function saveAll() {
  await saveCurrent()
  if (hasDraft()) await saveCurrent()
}

async function saveCurrent() {
  if (saveJob) return saveJob
  const current = note.value
  const draft = editor.value?.draft()
  if (!current || !draft?.dirty || uploading.value) return

  resetSaveClock()
  saveState.value = 'saving'
  saveJob = submitDraft(current, draft.content)
  try {
    await saveJob
  } finally {
    saveJob = undefined
    scheduleSave()
  }
}

async function submitDraft(current: Note, content: string) {
  const generation = editorKey.value
  try {
    const metadata = await api.saveNote(current.id, content, current.revision, protection.value?.unlock)
    if (generation !== editorKey.value) return
    note.value = { ...metadata, content }
    editor.value?.saved(content)
    notes.value = notes.value.map(row => row.id === metadata.id ? metadata : row)
    if (sort.value === 'updated_at') notes.value.sort((a, b) => b.updated_at.localeCompare(a.updated_at))
    saveState.value = 'idle'
    refreshSearch()
  } catch (cause) {
    if (generation === editorKey.value) {
      saveState.value = cause instanceof ApiError && cause.status === 409 ? 'conflict' : 'failed'
    }
    throw cause
  }
}

async function openNote(id: string, locate = false) {
  const selected = await api.note(id)
  if (locate && selected.notebook_id !== currentBookId.value) {
    const book: Scope = { kind: 'notebook', id: selected.notebook_id }
    notes.value = await api.notes(book, sort.value)
    scope.value = book
    reveal(selected.notebook_id)
  }
  selectEditor(selected)
  pane.value = 'editor'
  writeRoute()
}

function selectNote(id: string) {
  const locate = !!searchQuery.value
  if (note.value?.id === id && (!locate || note.value.notebook_id === currentBookId.value)) {
    pane.value = 'editor'
  } else {
    transition(() => openNote(id, locate))
  }
}

function selectScope(next: Scope) {
  const currentId = scope.value.kind === 'notebook' ? scope.value.id : undefined
  if (scope.value.kind === next.kind && (next.kind !== 'notebook' || next.id === currentId)) {
    clearSearch()
    pane.value = 'list'
  } else {
    transition(async () => {
      await loadView(next)
      clearSearch()
    })
  }
}

function searchLibrary() {
  submitQuery()
  if (searchQuery.value) {
    if (matchMedia('(max-width: 900px)').matches) {
      showNoteList()
      searchField.value?.blur()
    } else {
      pane.value = 'list'
    }
  }
}

function showNoteList() {
  if (unlockInput.value) unlockInput.value.value = ''
  if (protection.value) {
    transition(async () => {
      lockCurrentNote()
      pane.value = 'list'
    })
  } else {
    pane.value = 'list'
  }
}

function networkChanged() {
  online.value = navigator.onLine
  scheduleSave()
}

function toggle(id: string) {
  if (expanded.value.has(id)) expanded.value.delete(id)
  else expanded.value.add(id)
}

function changeSort(event: Event) {
  const select = event.target as HTMLSelectElement
  const next = select.value as Sort
  select.value = sort.value
  void run(async () => {
    if (scope.value.kind === 'trash') return
    notes.value = await api.notes(scope.value, next)
    sort.value = next
    writeRoute()
  })
}

function begin(spec: Command) {
  menu.value = null
  commandName.value = spec.name?.value ?? ''
  commandDestination.value = spec.destination?.value ?? ''
  command.value = spec
}

function submitCommand() {
  const task = command.value
  if (!task) return
  const name = commandName.value.trim()
  const destination = commandDestination.value
  command.value = null
  if (task.preservesDraft) void run(() => task.run(name, destination))
  else transition(() => task.run(name, destination))
}

function keepDraft() {
  const current = note.value
  if (!current || current.encrypted || !hasDraft()) return
  begin({
    title: '保留草稿为新笔记',
    name: { label: '笔记标题', value: Array.from(current.title).slice(0, 38).join('') + ' (冲突副本)' },
    preservesDraft: true,
    async run(title) {
      const draft = editor.value?.draft()
      if (!draft) return
      const created = await api.createNote(title, current.notebook_id, draft.content)
      await loadView({ kind: 'notebook', id: created.notebook_id }, created.id)
    },
  })
}

function newBook() {
  begin({
    title: '新建笔记本', name: { label: '笔记本名称', value: '' },
    destination: { label: '上级目录', value: currentBookId.value ?? '', choices: [rootOption, ...bookOptions.value] },
    async run(name, parent) {
      const created = await api.createNotebook(name, parent || null)
      await loadView({ kind: 'notebook', id: created.id })
    },
  })
}

function newNote() {
  if (!bookOptions.value.length) return
  begin({
    title: '新建笔记', name: { label: '笔记标题', value: '' },
    destination: { label: '所属笔记本', value: currentBookId.value ?? bookOptions.value[0].value, choices: bookOptions.value },
    async run(title, destination) {
      const created = await api.createNote(title, destination)
      await loadView({ kind: 'notebook', id: destination }, created.id, true)
    },
  })
}

function manageBook(book: Notebook) {
  if (busy.value) return
  const excluded = new Set([book.id, ...flatten(book.children).map(item => item.book.id)])
  async function update(fields: { name: string } | { parent_id: string | null }) {
    await api.updateNotebook(book.id, fields)
    await loadView({ kind: 'notebook', id: book.id }, note.value?.id)
  }

  menu.value = {
    title: book.name + ' 的笔记本操作',
    options: [
      {
        label: '重命名笔记本',
        run: () => begin({
          title: '重命名笔记本', name: { label: '笔记本名称', value: book.name },
          run: name => update({ name }),
        }),
      },
      {
        label: '移动笔记本',
        run: () => begin({
          title: '移动笔记本',
          destination: { label: '目标上级目录', value: book.parent_id ?? '',
            choices: [rootOption, ...bookOptions.value.filter(option => !excluded.has(option.value))] },
          run: (_, target) => update({ parent_id: target || null }),
        }),
      },
      { label: '导出笔记本', run: () => download({ notebook_id: book.id }) },
      {
        label: '删除笔记本', danger: true,
        run: () => begin({
          title: '删除笔记本', warning: '将「' + book.name + '」及其中的笔记和子笔记本移入回收站。',
          async run() {
            await api.deleteNotebook(book.id)
            const remaining = excluded.has(currentBookId.value ?? '') ? { kind: 'all' as const } : scope.value
            await loadView(remaining, note.value?.id)
          },
        }),
      },
    ],
  }
}

function manageNote(row: NoteSummary) {
  if (busy.value) return
  menu.value = {
    title: row.title + ' 的笔记操作',
    options: [
      { label: row.favorite ? '取消收藏' : '收藏笔记', run: () => toggleFavorite(row) },
      {
        label: '重命名笔记',
        run: () => begin({
          title: '重命名笔记', name: { label: '笔记标题', value: row.title },
          run: title => renameNote(row.id, title),
        }),
      },
      {
        label: row.encrypted ? '取消加密' : '加密笔记',
        run: () => {
          menu.value = null
          if (note.value?.id === row.id) {
            askPassword(row.id, row.encrypted ? 'disable' : 'enable')
          } else {
            transition(async () => {
              await openNote(row.id, !!searchQuery.value)
              askPassword(row.id, row.encrypted ? 'disable' : 'enable')
            })
          }
        },
      },
      { label: '导出 Markdown', run: () => exportNote(row) },
      {
        label: '移动笔记',
        run: () => begin({
          title: '移动笔记',
          destination: { label: '目标笔记本', value: row.notebook_id, choices: bookOptions.value },
          async run(_, notebookId) {
            await api.updateNote(row.id, { notebook_id: notebookId })
            await loadView({ kind: 'notebook', id: notebookId }, row.id)
          },
        }),
      },
      ...(!row.encrypted ? [{
        label: '复制笔记',
        run() {
          menu.value = null
          transition(async () => {
            const copy = await api.copyNote(row.id)
            await loadView({ kind: 'notebook', id: copy.notebook_id }, copy.id)
          })
        },
      }] : []),
      {
        label: '删除笔记', danger: true,
        run: () => begin({
          title: '删除笔记', warning: '将「' + row.title + '」移入回收站。',
          async run() {
            await api.deleteNote(row.id)
            await loadView(scope.value, note.value?.id === row.id ? undefined : note.value?.id)
          },
        }),
      },
    ],
  }
}

function unlockNote() {
  const current = note.value
  const input = unlockInput.value
  if (!current || !noteLocked.value || busy.value || !input?.value) return
  const password = input.value
  input.value = ''
  unlockError.value = ''
  void run(async () => {
    try {
      const result = await api.unlockNote(current.id, password)
      if (closed || unlockInput.value !== input) {
        void api.closeUnlock(current.id, result.unlock).catch(() => {})
        return
      }
      if (hasDraft()) {
        closeUnlock()
        saveState.value = current.revision === result.note.revision ? 'idle' : 'conflict'
      } else {
        selectEditor(result.note, true)
      }
      protection.value = { noteId: current.id, unlock: result.unlock }
      unlockExpired.value = false
    } catch (cause) {
      if (cause instanceof ApiError && [401, 403, 423].includes(cause.status)) throw cause
      unlockError.value = errorMessage(cause)
      input.focus()
    }
  })
}

function askPassword(id: string, mode: 'enable' | 'disable') {
  passwordError.value = ''
  passwordDialog.value = { id, mode }
}

function submitPassword(password: string, confirmation: string) {
  const dialog = passwordDialog.value
  if (!dialog || note.value?.id !== dialog.id) return
  passwordError.value = ''
  void run(async () => {
    try {
      await saveAll()
      const current = note.value!
      const updated = dialog.mode === 'enable'
        ? await api.enableEncryption(dialog.id, current.revision, password, confirmation)
        : await api.disableEncryption(dialog.id, current.revision, password)
      selectEditor(updated)
      const { content: _content, ...summary } = updated
      notes.value = notes.value.map(row => row.id === updated.id ? summary : row)
      if (updated.encrypted) searchResults.value = searchResults.value.filter(row => row.id !== updated.id)
      refreshSearch()
      notice.value = updated.encrypted ? '笔记已加密。' : '已取消加密。'
    } catch (cause) {
      if (cause instanceof ApiError && [401, 403, 423].includes(cause.status)) throw cause
      passwordError.value = errorMessage(cause)
    }
  })
}

async function renameNote(id: string, title: string) {
  await api.updateNote(id, { title })
  await loadView(scope.value, id)
}

async function editTitle() {
  if (!note.value || busy.value || uploading.value) return
  titleDraft.value = note.value.title
  editingTitle.value = true
  await nextTick()
  titleInput.value?.focus()
  titleInput.value?.select()
}

async function finishTitleEdit(save: boolean, restoreFocus = false) {
  if (!editingTitle.value) return
  const current = note.value
  const title = titleDraft.value.trim()
  editingTitle.value = false

  if (save && current && title && title !== current.title) {
    await run(async () => {
      await saveAll()
      await renameNote(current.id, title)
    })
  }

  if (restoreFocus) {
    await nextTick()
    if (document.activeElement === document.body && note.value?.id === current?.id) titleButton.value?.focus()
  }
}

function titleKeydown(event: KeyboardEvent) {
  if (event.isComposing || (event.key !== 'Enter' && event.key !== 'Escape')) return
  event.preventDefault()
  void finishTitleEdit(event.key === 'Enter', true)
}

function toggleFavorite(row: NoteSummary) {
  menu.value = null
  void run(async () => {
    if (saveJob) await saveJob
    const saved = await api.favorite(row.id, !row.favorite)
    notes.value = notes.value.map(item => item.id === saved.id ? saved : item)
      .filter(item => scope.value.kind !== 'favorites' || item.favorite)
    if (note.value?.id === saved.id) note.value = { ...note.value, favorite: saved.favorite }
    refreshSearch()
  })
}

function restoreItem(item: TrashEntry) {
  const notebook = item.kind === 'notebook'
  const choices = notebook ? [rootOption, ...bookOptions.value] : bookOptions.value
  if (!choices.length) {
    error.value = '请先创建一个用于恢复的笔记本。'
    return
  }
  const original = choices.find(choice => choice.value === (item.parent_id ?? ''))
  begin({
    title: '恢复「' + item.name + '」',
    name: { label: '恢复名称', value: item.name },
    destination: { label: '恢复位置', value: original?.value ?? choices[0].value, choices },
    async run(name, destination) {
      await api.restoreTrash(item.id, name, destination || null)
      await loadView({ kind: 'trash' })
      notice.value = '已恢复「' + name + '」。'
    },
  })
}

function purgeItem(item: TrashEntry) {
  begin({
    title: '彻底删除',
    warning: '彻底删除「' + item.name + '」' + (item.kind === 'notebook' ? '及其中的笔记和子笔记本' : '') + '。此操作无法撤销。',
    async run() {
      await api.purgeTrash(item.id)
      await loadView({ kind: 'trash' })
    },
  })
}

function emptyTrash() {
  begin({
    title: '清空回收站',
    warning: '彻底删除回收站里的所有笔记本和笔记。此操作无法撤销。',
    async run() {
      await api.emptyTrash()
      await loadView({ kind: 'trash' })
      notice.value = '回收站已清空。'
    },
  })
}

function importFiles(files: File[], paths: string[], name: string, parent: string) {
  importOpen.value = false
  transition(async () => {
    const imported = await api.importMarkdown(files, paths, name, parent)
    clearSearch()
    await loadView({ kind: 'notebook', id: imported.notebook_id })
    notice.value = '已导入 ' + imported.notes + ' 篇笔记、' + imported.attachments + ' 个附件。'
  })
}

function download(target: { note_id?: string; notebook_id?: string } = {}) {
  menu.value = null
  void run(async () => {
    const skipped = await api.downloadMarkdown(target)
    if (skipped) notice.value = `导出已跳过 ${skipped} 篇加密笔记。`
  })
}

function exportNote(row: NoteSummary) {
  if (!row.encrypted) return download({ note_id: row.id })

  const access = protection.value
  if (access?.noteId !== row.id) {
    menu.value = null
    if (note.value?.id !== row.id) transition(() => openNote(row.id, !!searchQuery.value))
    notice.value = '请在编辑区解锁，再通过笔记菜单导出。'
    return
  }

  begin({
    title: '导出明文',
    warning: '导出文件内的正文和附件可直接读取。确定导出这篇笔记？',
    confirm: '导出明文',
    preservesDraft: true,
    async run() {
      await saveAll()
      await api.downloadMarkdown({ note_id: row.id }, access.unlock)
    },
  })
}

function signOut() {
  transition(async () => { await api.logout(); emit('signedOut') })
}

function showLoginPassword() {
  settingsOpen.value = false
  loginPasswordError.value = ''
  loginPasswordOpen.value = true
}

function changeLoginPassword(current: string, password: string, confirmation: string) {
  loginPasswordError.value = ''
  void run(async () => {
    try {
      if (protection.value) await saveAll()
      await api.changePassword(current, password, confirmation)
      lockCurrentNote()
      loginPasswordOpen.value = false
      notice.value = '登录密码已更新。'
    } catch (cause) {
      if (cause instanceof ApiError && [401, 403].includes(cause.status)) throw cause
      if (cause instanceof ApiError && cause.code === 'note_locked') {
        loginPasswordOpen.value = false
        reportError(cause)
        return
      }
      loginPasswordError.value = errorMessage(cause)
    }
  })
}

function beforeUnload(event: BeforeUnloadEvent) {
  if (!hasDraft() && !saveJob && !uploading.value) return
  event.preventDefault()
  event.returnValue = true
}

function lockCurrentNote() {
  if (!protection.value || !note.value) return
  const { content: _content, ...locked } = note.value
  selectEditor(locked)
}

function saveShortcut(event: KeyboardEvent) {
  if (event.key.toLowerCase() !== 's' || !(event.ctrlKey || event.metaKey) ||
      !note.value || menu.value || command.value || pending.value || passwordDialog.value || settingsOpen.value ||
      loginPasswordOpen.value || importOpen.value) return
  event.preventDefault()
  event.stopPropagation()
  if (editingTitle.value) void finishTitleEdit(true, true)
  else void run(saveAll, 'save')
}

onMounted(() => {
  window.addEventListener('beforeunload', beforeUnload)
  window.addEventListener('pagehide', lockCurrentNote)
  window.addEventListener('online', networkChanged)
  window.addEventListener('offline', networkChanged)
  void init()
})
onUnmounted(() => {
  closed = true
  closeUnlock()
  cancelSaveTimer()
  window.removeEventListener('beforeunload', beforeUnload)
  window.removeEventListener('pagehide', lockCurrentNote)
  window.removeEventListener('online', networkChanged)
  window.removeEventListener('offline', networkChanged)
})

const widths = ref([220, 260])
const storageKey = 'mdnote.columnWidths'
let drag: { column: number; x: number; width: number } | null = null
try {
  const saved = JSON.parse(localStorage.getItem(storageKey) ?? 'null')
  if (Array.isArray(saved) && saved.length === 2 && saved.every(Number.isFinite)) {
    widths.value = [clamp(0, saved[0]), clamp(1, saved[1])]
  }
} catch { /* storage can be unavailable in private mode */ }

function clamp(index: number, width: number) {
  return Math.round(Math.min(index === 0 ? 310 : 370, Math.max(index === 0 ? 176 : 210, width)))
}

function startResize(event: PointerEvent, column: number) {
  if (event.button !== 0) return
  drag = { column, x: event.clientX, width: widths.value[column] }
  const splitter = event.currentTarget as HTMLElement
  splitter.setPointerCapture(event.pointerId)
  event.preventDefault()
}

function resize(event: PointerEvent) {
  if (drag) widths.value[drag.column] = clamp(drag.column, drag.width + event.clientX - drag.x)
}

function storeWidths() {
  drag = null
  try { localStorage.setItem(storageKey, JSON.stringify(widths.value)) } catch { /* optional */ }
}

function keyboardResize(event: KeyboardEvent, column: number) {
  if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return
  event.preventDefault()
  widths.value[column] = clamp(column, widths.value[column] + (event.key === 'ArrowLeft' ? -16 : 16))
  storeWidths()
}
</script>

<template>
  <main class="workspace" :class="'pane-' + pane" @keydown.capture="saveShortcut">
    <header class="workspace-header">
      <div class="workspace-brand"><span class="brand-mark" aria-hidden="true">M</span> MDNote</div>
      <form class="library-search" role="search" @submit.prevent="searchLibrary">
        <input ref="searchField" v-model="searchInput" type="search" aria-label="全文检索"
          placeholder="搜索标题或正文" maxlength="256" autocomplete="off"
          @keydown.esc.prevent="clearSearch">
        <button class="button" type="submit" :disabled="!initialized">搜索</button>
        <button v-if="searchInput || searchQuery" class="icon-button clear-search" type="button"
          aria-label="清除搜索" @click="clearSearch">×</button>
      </form>
      <div class="header-actions">
        <span v-if="note" class="save-indicator" :class="{ warning: dirty || saveState === 'conflict' }" role="status">
          <span class="status-dot" aria-hidden="true"></span>{{ saveLabel }}
        </span>
        <span class="username" :title="user.username">{{ user.username }}</span>
        <button type="button" class="button" @click="settingsOpen = true">设置</button>
        <button type="button" class="button" :disabled="!!busy || uploading" @click="signOut">退出登录</button>
      </div>
    </header>

    <div v-if="!online" class="network-banner" role="status">网络已断开。当前页保留编辑内容。</div>
    <div v-if="notice" class="workspace-notice" role="status">
      {{ notice }} <button class="icon-button" aria-label="关闭通知" @click="notice = ''">×</button>
    </div>
    <div v-if="error" class="workspace-error" role="alert">
      {{ error }}
      <button v-if="needsIndexRepair" class="button" :disabled="!!busy" @click="repairIndex">重建索引</button>
      <button v-else-if="!initialized" class="button" :disabled="!!busy" @click="init">重试</button>
      <button v-else class="icon-button" aria-label="关闭提示" @click="error = ''">×</button>
    </div>

    <div class="panels" :style="{ '--left-width': widths[0] + 'px', '--list-width': widths[1] + 'px' }">
      <aside class="sidebar panel" aria-label="笔记本" :inert="!!busy || uploading">
        <div class="sidebar-top">
          <button type="button" class="button primary new-note" :disabled="!bookOptions.length" @click="newNote">
            <span aria-hidden="true">+</span> 新建笔记
          </button>
        </div>
        <nav class="virtual-views" aria-label="笔记视图">
          <button v-for="view in virtualViews" :key="view.kind" type="button"
            :class="{ selected: scope.kind === view.kind }" :aria-current="scope.kind === view.kind ? 'true' : undefined"
            @click="selectScope({ kind: view.kind })"><span :class="view.icon" aria-hidden="true"></span>{{ view.label }}</button>
        </nav>
        <div class="sidebar-heading">
          <h2>笔记本</h2>
          <button class="icon-button" type="button" aria-label="新建笔记本" @click="newBook">+</button>
        </div>
        <div class="tree-scroll">
          <NotebookTree :notebooks="tree" :active-id="currentBookId" :expanded="expanded"
            @select="selectScope({ kind: 'notebook', id: $event.id })" @toggle="toggle" @manage="manageBook" />
          <button v-if="initialized && !tree.length" class="button quiet first-book" @click="newBook">创建第一个笔记本</button>
        </div>
        <div class="library-actions">
          <button class="button quiet" type="button" @click="importOpen = true">导入 Markdown</button>
          <button class="button quiet" type="button" @click="download()">导出笔记库</button>
        </div>
        <footer class="sidebar-footer">
          <a href="https://github.com/anubisred253/mdnote" target="_blank" rel="noopener noreferrer">
            <svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true" fill="currentColor">
              <path d="M6.766 11.328c-2.063-.25-3.516-1.734-3.516-3.656 0-.781.281-1.625.75-2.188-.203-.515-.172-1.609.063-2.062.625-.078 1.468.25 1.968.703.594-.187 1.219-.281 1.985-.281.765 0 1.39.094 1.953.265.484-.437 1.344-.765 1.969-.687.218.422.25 1.515.046 2.047.5.593.766 1.39.766 2.203 0 1.922-1.453 3.375-3.547 3.64.531.344.89 1.094.89 1.954v1.625c0 .468.391.734.86.547C13.781 14.359 16 11.53 16 8.03 16 3.61 12.406 0 7.984 0 3.563 0 0 3.61 0 8.031a7.88 7.88 0 0 0 5.172 7.422c.422.156.828-.125.828-.547v-1.25c-.219.094-.5.156-.75.156-1.031 0-1.64-.562-2.078-1.609-.172-.422-.36-.672-.719-.719-.187-.015-.25-.093-.25-.187 0-.188.313-.328.625-.328.453 0 .844.281 1.25.86.313.452.64.655 1.031.655s.641-.14 1-.5c.266-.265.47-.5.657-.656" />
            </svg>
            GitHub
          </a>
          <span>v{{ version }}</span>
        </footer>
      </aside>

      <div class="splitter" role="separator" tabindex="0" aria-orientation="vertical" aria-label="调整笔记本栏宽"
        :aria-valuenow="widths[0]" :aria-valuemin="176" :aria-valuemax="310"
        @pointerdown="startResize($event, 0)" @pointermove="resize" @lostpointercapture="storeWidths"
        @keydown="keyboardResize($event, 0)"></div>

      <section class="notes-panel panel" aria-label="笔记列表" :inert="!!busy || uploading">
        <header class="notes-heading">
          <button class="button mobile-back" type="button" @click="pane = 'tree'">‹ 笔记本</button>
          <h2 :title="searchQuery || scopeTitle">{{ searchQuery ? '搜索结果' : scopeTitle }}</h2>
          <div v-if="searchQuery" class="search-summary" aria-live="polite">
            <span>{{ searching ? '正在检索…' : '“' + searchQuery + '” · ' + searchResults.length + (searchHasMore ? '+' : '') + ' 篇' }}</span>
          </div>
          <div v-else-if="showTrash" class="list-settings">
            <span>{{ trashItems.length }} 项</span>
            <button type="button" class="button danger" :disabled="!trashItems.length" @click="emptyTrash">清空回收站</button>
          </div>
          <div v-else class="list-settings">
            <span>{{ notes.length }} 篇笔记</span>
            <select aria-label="笔记排序" :value="sort" @change="changeSort">
              <option value="updated_at">最近修改</option>
              <option value="created_at">创建时间</option>
              <option value="title">标题</option>
            </select>
            <button class="icon-button mobile-new-note" type="button" aria-label="在当前视图新建笔记"
              :disabled="!bookOptions.length" @click="newNote">+</button>
          </div>
        </header>
        <div v-if="searchQuery && (searchError || searchSkipped)" class="search-notice">
          <p v-if="searchError" role="alert">{{ searchError }}</p>
          <p v-if="searchSkipped" role="status">{{ searchSkipped }} 篇笔记的源文件有变更或缺失，暂未纳入检索。</p>
          <button v-if="searchError" type="button" class="button quiet" :disabled="searching" @click="refreshSearch">重试检索</button>
          <button v-if="searchUnavailable || searchSkipped" type="button" class="button quiet"
            :disabled="searching" @click="rebuildSearch">重建索引</button>
        </div>
        <template v-if="showTrash">
          <p v-if="!trashItems.length" class="notes-empty muted">回收站是空的。</p>
          <ul v-else class="trash-list">
            <li v-for="item in trashItems" :key="item.id">
              <strong>{{ item.name }}</strong>
              <span class="muted">{{ item.original_path.replace(/^notebooks\//, '') }}</span>
              <span class="muted" v-if="item.kind === 'notebook'">笔记本 · {{ item.notes_count }} 篇笔记</span>
              <div class="trash-actions">
                <button type="button" class="button" :aria-label="'恢复 ' + item.name" @click="restoreItem(item)">恢复</button>
                <button type="button" class="button danger" :aria-label="'彻底删除 ' + item.name" @click="purgeItem(item)">彻底删除</button>
              </div>
            </li>
          </ul>
        </template>
        <p v-else-if="initialized && !visibleNotes.length && !searching && !searchError" class="notes-empty muted">
          {{ searchQuery ? '没有找到匹配的笔记。' : '此处还没有笔记。' }}
        </p>
        <ul v-else class="note-list" :aria-busy="searching">
          <li v-for="item in visibleNotes" :key="item.id" @contextmenu.prevent="manageNote(item)">
            <button type="button" :class="{ selected: note?.id === item.id }" :aria-label="'打开笔记 ' + item.title"
              :aria-current="note?.id === item.id ? 'true' : undefined" @click="selectNote(item.id)">
              <span class="note-list-title"><span v-if="item.favorite" class="favorite-mark" aria-label="已收藏">★ </span>{{ item.title }}</span>
              <span class="note-excerpt">{{ item.encrypted ? '加密笔记' : item.excerpt || '空白笔记' }}</span>
              <span class="note-list-meta">
                <span v-if="searchQuery" class="note-location" :title="searchLocation.get(item.id)">{{ searchLocation.get(item.id) }}</span>
                <time :datetime="item.updated_at">{{ dateFormat.format(new Date(item.updated_at)) }}</time>
              </span>
            </button>
          </li>
        </ul>
        <button v-if="searchQuery && searchHasMore" class="button quiet search-more" :disabled="searching" @click="moreSearch">加载更多</button>
      </section>

      <div class="splitter" role="separator" tabindex="0" aria-orientation="vertical" aria-label="调整笔记列表栏宽"
        :aria-valuenow="widths[1]" :aria-valuemin="210" :aria-valuemax="370"
        @pointerdown="startResize($event, 1)" @pointermove="resize" @lostpointercapture="storeWidths"
        @keydown="keyboardResize($event, 1)"></div>

      <section class="editor-panel panel" aria-label="正文编辑区">
        <header v-if="note" class="editor-header" :inert="!!busy || uploading">
          <button class="button mobile-back" type="button" @click="showNoteList">‹ 笔记</button>
          <div class="editor-title">
            <div class="editor-location" :title="noteBookLabel">{{ noteBookLabel }}</div>
            <h1>
              <input v-if="editingTitle" ref="titleInput" v-model="titleDraft" class="title-input" aria-label="笔记标题"
                @keydown="titleKeydown" @blur="finishTitleEdit(true)">
              <button v-else ref="titleButton" class="title-button" type="button" :title="'重命名：' + note.title"
                @click="editTitle">{{ note.title }}</button>
            </h1>
          </div>
          <div class="editor-actions">
            <button v-if="saveState === 'conflict'" class="button" type="button" @click="transition(() => openNote(note!.id))">重新载入</button>
            <button v-if="saveState === 'conflict' && dirty && !note.encrypted" class="button primary" type="button" @click="keepDraft">另存为新笔记</button>
            <button v-else class="button primary" type="button" title="Ctrl+S / ⌘S"
              :disabled="!ready || !dirty || saveState === 'saving' || uploading"
              @click="run(saveAll, 'save')">{{ saveState === 'failed' ? '重试保存' : '保存' }}</button>
            <button class="icon-button favorite-toggle" type="button" :aria-pressed="note.favorite"
              :aria-label="note.favorite ? '取消收藏' : '收藏笔记'" @click="toggleFavorite(note)">{{ note.favorite ? '★' : '☆' }}</button>
            <button class="icon-button" type="button" aria-label="笔记操作" @click="manageNote(note)">⋯</button>
          </div>
        </header>
        <div v-if="note && noteLocked" :key="'unlock-' + editorKey" class="editor-empty locked-note">
          <form class="command-form unlock-form" autocomplete="off" @submit.prevent="unlockNote">
            <h2>{{ unlockExpired ? '解锁已过期' : '这篇笔记已加密' }}</h2>
            <input ref="unlockInput" type="password" aria-label="笔记密码" placeholder="请输入笔记密码"
              autocomplete="new-password" :readonly="!!busy" required>
            <p v-if="unlockError" class="message error" role="alert">{{ unlockError }}</p>
            <button type="submit" class="button primary" :disabled="!!busy">解锁笔记</button>
          </form>
        </div>
        <!-- Keep an unsaved draft mounted while renewing an expired unlock. -->
        <div v-if="note && (!noteLocked || protection)" v-show="!noteLocked" class="editor-body" :inert="busy === 'command'">
          <MarkdownEditor :key="editorKey" ref="editor" :content="note.content ?? ''" :relative-path="note.relative_path"
            :protection="protection"
            @ready="editorReady" @change="onEditorChange" @uploading="onUpload" @upload-error="reportError" />
        </div>
        <div v-else-if="!note" class="editor-empty">
          <span class="paper-mark" aria-hidden="true"><i></i><i></i><i></i></span>
          <h2>{{ initialized ? '选择一篇笔记' : '正在读取笔记库…' }}</h2>
          <button v-if="initialized" type="button" class="button quiet mobile-back" @click="pane = 'list'">返回笔记列表</button>
        </div>
        <footer v-if="note" class="editor-footer"><span>Markdown · UTF-8</span><span>修订 {{ note.revision }}</span></footer>
      </section>
    </div>

    <NotePasswordDialog v-if="passwordDialog" :key="passwordDialog.mode + passwordDialog.id" :mode="passwordDialog.mode"
      :busy="!!busy" :error="passwordError" @close="passwordDialog = null" @submit="submitPassword" />
    <DialogShell v-else-if="pending" key="draft" title="有未保存的修改" @close="cancelTransition">
      <p>在继续前，选择如何处理当前笔记的修改。</p>
      <div class="dialog-actions">
        <button class="button" autofocus @click="cancelTransition">继续编辑</button>
        <button class="button danger" @click="continueTransition(false)">放弃修改</button>
        <button class="button primary" :disabled="saveState === 'conflict'" @click="continueTransition(true)">保存并继续</button>
      </div>
    </DialogShell>
    <DialogShell v-else-if="command" key="command" :title="command.title" @close="command = null">
      <form class="command-form" @submit.prevent="submitCommand">
        <p v-if="command.warning">{{ command.warning }}</p>
        <label v-if="command.name">{{ command.name.label }}
          <input v-model="commandName" required autofocus>
        </label>
        <label v-if="command.destination">{{ command.destination.label }}
          <select v-model="commandDestination" :autofocus="!command.name">
            <option v-for="choice in command.destination.choices" :key="choice.value" :value="choice.value">{{ choice.label }}</option>
          </select>
        </label>
        <div class="dialog-actions">
          <button class="button" type="button" :autofocus="!!command.warning" @click="command = null">取消</button>
          <button class="button" :class="command.warning && !command.confirm ? 'danger' : 'primary'"
            :disabled="!!command.name && !commandName.trim()">{{ command.confirm ?? (command.warning ? '确认删除' : '确定') }}</button>
        </div>
      </form>
    </DialogShell>
    <DialogShell v-else-if="menu" key="actions" :title="menu.title" dismiss-on-backdrop @close="menu = null">
      <div class="command-options">
        <button v-for="action in menu.options" :key="action.label" class="button"
          :class="{ danger: action.danger }" @click="action.run">{{ action.label }}</button>
      </div>
    </DialogShell>
    <ChangePasswordDialog v-else-if="loginPasswordOpen" :busy="!!busy || uploading" :error="loginPasswordError"
      @close="loginPasswordOpen = false" @submit="changeLoginPassword" />
    <SettingsDialog v-else-if="settingsOpen" @close="settingsOpen = false" @change-password="showLoginPassword" />
    <ImportDialog v-else-if="importOpen" :choices="bookOptions" :current="currentBookId"
      @close="importOpen = false" @submit="importFiles" />
  </main>
</template>
