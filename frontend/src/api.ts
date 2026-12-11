export interface User { id: number; username: string }
export interface Notebook { id: string; name: string; parent_id: string | null; children: Notebook[] }
export interface NoteSummary {
  id: string; title: string; notebook_id: string; relative_path: string; excerpt: string; revision: number; updated_at: string
  favorite: boolean
}
export interface Note extends NoteSummary { content: string }
export interface SearchResult extends NoteSummary { notebook_path: string }
interface SearchReport { results: SearchResult[]; has_more: boolean; skipped: number }
type NotesScope = { kind: 'all' | 'recent' | 'favorites' } | { kind: 'notebook'; id: string }
export type Scope = NotesScope | { kind: 'trash' }
export type Sort = 'updated_at' | 'created_at' | 'title'
type Body = Record<string, string | number | boolean | null>
type Session = { user: User | null; csrf_token: string }
export interface TrashEntry {
  id: string; kind: 'note' | 'notebook'; name: string; original_path: string
  parent_id: string | null; notes_count: number; trashed_at: string
}
export type ImportResult = { notebook_id: string; notes: number; attachments: number }
export interface Attachment {
  id: string
  original_name: string
  relative_path: string
  image: boolean
  size: number
}

let csrfToken = ''

export class ApiError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code)
  }
}

async function send(path: string, method: string, body?: Body | FormData, download = false) {
  const headers = new Headers({ Accept: download ? '*/*' : 'application/json' })
  if (method !== 'GET') headers.set('X-CSRF-Token', csrfToken)
  const multipart = body instanceof FormData
  if (body && !multipart) headers.set('Content-Type', 'application/json')
  let response: Response
  try {
    response = await fetch('/api' + path, {
      method, headers, credentials: 'same-origin', body: multipart ? body : body && JSON.stringify(body),
      signal: AbortSignal.timeout(multipart || download ? 120_000 : 20_000),
    })
  } catch (error) {
    if (error instanceof DOMException && error.name === 'TimeoutError') {
      throw new ApiError(0, 'request_timeout')
    }
    throw error
  }
  if (!response.ok) {
    const error: { error?: string } = await response.json().catch(() => ({}))
    throw new ApiError(response.status, error.error ?? 'request_failed')
  }
  return response
}

async function request<T>(path: string, method = 'GET', body?: Body | FormData): Promise<T> {
  const response = await send(path, method, body)
  return response.status === 204 ? undefined as T : await response.json() as T
}

async function session(method: 'GET' | 'POST', body?: Body) {
  const result = await request<Session>('/session', method, body)
  csrfToken = result.csrf_token
  return result.user
}

const bookPath = (id: string) => '/notebooks/' + encodeURIComponent(id)
const notePath = (id: string) => '/notes/' + encodeURIComponent(id)

export const api = {
  session: () => session('GET'),
  login: (username: string, password: string) => session('POST', { username, password }),
  async logout() { await request<void>('/session', 'DELETE'); csrfToken = '' },
  notebooks: async () => (await request<{ notebooks: Notebook[] }>('/notebooks')).notebooks,
  createNotebook: async (name: string, parent_id: string | null) =>
    (await request<{ notebook: Notebook }>('/notebooks', 'POST', { name, parent_id })).notebook,
  updateNotebook: (id: string, data: Body) => request(bookPath(id), 'PATCH', data),
  deleteNotebook: (id: string) => request<void>(bookPath(id) + '?recursive=true', 'DELETE'),
  async notes(scope: NotesScope, sort: Sort) {
    const query = new URLSearchParams({ sort })
    if (scope.kind === 'notebook') query.set('notebook_id', scope.id)
    else query.set('view', scope.kind)
    return (await request<{ notes: NoteSummary[] }>('/notes?' + query)).notes
  },
  note: async (id: string) => (await request<{ note: Note }>(notePath(id))).note,
  createNote: async (title: string, notebook_id: string, content = '') =>
    (await request<{ note: NoteSummary }>('/notes', 'POST', { title, notebook_id, content })).note,
  saveNote: async (id: string, content: string, base_revision: number) =>
    (await request<{ note: NoteSummary }>(notePath(id) + '/content', 'PUT', { content, base_revision })).note,
  updateNote: (id: string, data: Body) => request(notePath(id), 'PATCH', data),
  copyNote: async (id: string) =>
    (await request<{ note: NoteSummary }>(notePath(id) + '/copy', 'POST')).note,
  deleteNote: (id: string) => request<void>(notePath(id), 'DELETE'),
  favorite: async (id: string, favorite: boolean) =>
    (await request<{ note: NoteSummary }>(notePath(id) + '/favorite', 'PUT', { favorite })).note,
  trash: async () => (await request<{ trash: TrashEntry[] }>('/trash')).trash,
  restoreTrash: (id: string, name: string, parent_id: string | null) =>
    request<void>('/trash/' + encodeURIComponent(id) + '/restore', 'POST', { name, parent_id }),
  purgeTrash: (id: string) => request<void>('/trash/' + encodeURIComponent(id), 'DELETE'),
  async importMarkdown(files: File[], paths: string[], name: string, parent: string) {
    const form = new FormData()
    form.set('name', name)
    form.set('parent_id', parent)
    form.set('paths', JSON.stringify(paths))
    for (const file of files) form.append('files[]', file)
    return (await request<{ imported: ImportResult }>('/import', 'POST', form)).imported
  },
  async downloadMarkdown(scope: { note_id?: string; notebook_id?: string } = {}) {
    const query = new URLSearchParams(scope)
    const response = await send('/export?' + query, 'GET', undefined, true)
    const encoded = response.headers.get('content-disposition')?.match(/filename\*=UTF-8''([^;]+)/i)?.[1]
    const anchor = document.createElement('a')
    const url = URL.createObjectURL(await response.blob())
    anchor.href = url
    anchor.download = encoded ? decodeURIComponent(encoded) : 'MDNote.zip'
    anchor.click()
    setTimeout(() => URL.revokeObjectURL(url), 30_000)
  },
  async search(query: string, offset: number) {
    const params = new URLSearchParams({ q: query, offset: String(offset) })
    return (await request<{ search: SearchReport }>('/search?' + params)).search
  },
  rebuildSearch: () => request('/search/rebuild', 'POST', {}),
  async uploadAttachment(file: File) {
    const form = new FormData()
    form.set('file', file)
    return (await request<{ attachment: Attachment }>('/attachments', 'POST', form)).attachment
  },
}

const messages: Record<string, string> = {
  invalid_credentials: '账户名或密码有误。',
  rate_limited: '登录尝试过于频繁，请稍后重试。',
  not_found: '该笔记或笔记本已不存在。',
  name_conflict: '目标目录中已有同名项目。',
  invalid_name: '名称无效，请检查长度和文件名字符。',
  notebook_not_empty: '请先移出或删除此笔记本中的笔记和子笔记本。',
  restore_destination_required: '原笔记本已不存在，请选择恢复位置。',
  missing_export_attachment: '有附件缺失。请检查笔记中的附件链接后重试。',
  invalid_import: '无法读取所选文件，请重新选择。',
  invalid_import_path: '导入文件的名称或目录层级不受支持。',
  invalid_import_encoding: '请将 Markdown 文件保存为 UTF-8 后重试。',
  import_needs_markdown: '请选择至少一个 .md 文件。',
  transfer_too_large: '文件数量或大小超出本次导入或导出的限制。',
  notebook_cycle: '笔记本无法移到自身或其子目录。',
  content_too_large: '正文太大，超过 8 MiB。',
  attachment_too_large: '附件太大，单个文件上限为 16 MiB。',
  invalid_file: '无法上传空文件或读取此附件。',
  unparsed_attachment_markup: '附件链接使用了无法安全迁移的写法，请改为行内 Markdown 链接后重试。',
  revision_conflict: '服务器已有更新版本。当前编辑内容已保留。',
  external_change: '磁盘上的文件已变更。当前编辑内容已保留。',
  unsafe_path: '文件路径已变更，无法访问。',
  recovery_required: '笔记库正在等待故障恢复，请稍后重试。',
  storage_unavailable: '笔记库暂不可用，请稍后重试。',
  invalid_search: '搜索词最长 256 字节，最多 12 个词。',
  search_index_unavailable: '检索索引暂不可用。',
  request_timeout: '服务器响应超时，请稍后重试。',
}

export function errorMessage(error: unknown) {
  if (error instanceof ApiError) return messages[error.code] ?? `操作未完成（HTTP ${error.status}）。`
  return '无法连接 MDNote，请稍后重试。'
}
