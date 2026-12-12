<script setup lang="ts">
import { onMounted, onUnmounted, ref, watch } from 'vue'
import { darkTheme } from './preferences'
import Vditor from 'vditor'
import 'vditor/dist/index.css'
import { api } from './api'

const props = defineProps<{
  content: string
  relativePath: string
  protection?: { noteId: string; unlock: string }
}>()
const emit = defineEmits<{
  ready: []
  change: [dirty: boolean]
  uploading: [active: boolean]
  uploadError: [cause: unknown]
}>()
const host = ref<HTMLDivElement>()
let editor: Vditor | undefined
let baseline: string | undefined
let busy = false
let base: HTMLBaseElement | undefined

function draft() {
  if (!editor || baseline === undefined) return null
  const content = editor.getValue()
  return { content, dirty: content !== baseline }
}

function saved(content: string) {
  baseline = content
  onInput()
}

function onInput() {
  const value = draft()
  if (value) emit('change', value.dirty)
}

function onNativeInput() {
  if (baseline !== undefined) emit('change', true)
}

function focus() { editor?.focus() }
defineExpose({ draft, saved, focus })

function guardLink(event: MouseEvent) {
  if (!(event.target instanceof Element)) return
  const link = event.target.closest('a[href], a[xlink\\:href]')
  const href = link?.getAttribute('href') ?? link?.getAttribute('xlink:href')
  if (!link || href == null) return

  let safe = false
  try {
    safe = !!href.trim() && ['https:', 'http:', 'mailto:'].includes(new URL(href, document.baseURI).protocol)
  } catch { /* a malformed address is blocked below */ }

  if (!safe) {
    event.preventDefault()
    event.stopImmediatePropagation()
  } else if (link.getAttribute('target') === '_blank') {
    link.setAttribute('rel', 'noopener noreferrer')
  }
}

function enableCodeCopy(_code: HTMLElement, menu: HTMLElement) {
  const control = menu.querySelector<HTMLElement>('span[onclick]')
  const buffer = menu.querySelector('textarea')
  if (!control || !buffer) return
  menu.classList.add('keyboard-code-copy')
  buffer.tabIndex = -1
  buffer.setAttribute('aria-hidden', 'true')
  control.removeAttribute('onclick')
  control.removeAttribute('onmouseover')
  control.setAttribute('role', 'button')
  control.tabIndex = 0

  control.addEventListener('click', async event => {
    event.preventDefault()
    event.stopPropagation()
    try {
      if (navigator.clipboard) {
        await navigator.clipboard.writeText(buffer.value)
      } else {
        buffer.select()
        if (!document.execCommand('copy')) throw new Error('Copy unavailable')
        control.focus()
      }
      control.setAttribute('aria-label', '已复制')
    } catch {
      control.setAttribute('aria-label', '复制失败')
    }
  })
  control.addEventListener('keydown', event => {
    if (event.key !== 'Enter' && event.key !== ' ') return
    event.preventDefault()
    control.click()
  })
}

function caret(instance: Vditor) {
  if (instance.getCurrentMode() === 'sv') {
    const input = host.value?.querySelector<HTMLTextAreaElement>('textarea.vditor-sv')
    if (input) {
      const position = input.selectionStart
      return () => input.setSelectionRange(position, position)
    }
  }
  const selection = window.getSelection()
  if (!selection?.rangeCount || !host.value?.contains(selection.anchorNode)) return () => {}
  const range = selection.getRangeAt(0).cloneRange()
  range.collapse(true)
  return () => {
    if (!range.startContainer.isConnected) return
    selection.removeAllRanges()
    selection.addRange(range)
  }
}

async function uploadFiles(files: File[]) {
  const instance = editor
  if (!instance || busy || !files.length) return null
  const restore = caret(instance)
  const links: string[] = []
  let failure: unknown
  busy = true
  emit('uploading', true)
  instance.disabled()

  try {
    const prefix = '../'.repeat(props.relativePath.split('/').length - 1)
    for (const file of files) {
      const attachment = await api.uploadAttachment(file, props.protection)
      const label = attachment.original_name
        .replaceAll('&', '&amp;')
        .replace(/[\\[\]<>*_~!]/g, '\\$&')
      links.push((attachment.image ? '!' : '') + '[' + label + '](' + prefix + attachment.relative_path + ')')
    }
  } catch (cause) {
    failure = cause
  } finally {
    busy = false
    if (editor === instance) {
      try {
        instance.enable()
        if (links.length) {
          instance.focus()
          restore()
          instance.insertMD(links.join('\n\n'))
          onInput()
        }
      } catch (cause) {
        failure ??= cause
      }
      emit('uploading', false)
      if (failure) emit('uploadError', failure)
    }
  }
  return null
}

onMounted(() => {
  if (!host.value) return
  base = document.createElement('base')
  updateBase()
  document.head.append(base)
  const instance = new Vditor(host.value, {
    value: props.content, cdn: location.origin + '/vditor', lang: 'zh_CN', mode: 'ir',
    theme: darkTheme.value ? 'dark' : 'classic',
    height: '100%', minHeight: 230, cache: { enable: false },
    toolbar: ['headings', 'bold', 'italic', '|', 'list', 'ordered-list', 'check', 'quote',
      '|', 'link', 'upload', 'table', 'inline-code', 'code', '|', 'undo', 'redo', 'outline', 'edit-mode'],
    upload: { multiple: true, handler: uploadFiles },
    outline: { enable: false, position: 'right' },
    preview: {
      markdown: { sanitize: true },
      theme: { current: darkTheme.value ? 'dark' : 'light' },
      math: { engine: 'KaTeX' },
      render: { media: { enable: false } },
      hljs: { style: darkTheme.value ? 'github-dark' : 'github', renderMenu: enableCodeCopy },
    },
    after: () => {
      if (!editor) { instance.destroy(); return }
      applyTheme()
      baseline = editor.getValue()
      host.value?.querySelector('input[type="file"]')?.setAttribute('aria-label', '插入附件')
      emit('ready')
    },
    input: onInput,
  })
  editor = instance
})

function applyTheme() {
  const dark = darkTheme.value
  editor?.setTheme(dark ? 'dark' : 'classic', dark ? 'dark' : 'light', dark ? 'github-dark' : 'github')
}
watch(darkTheme, () => { if (baseline !== undefined) applyTheme() })
watch(() => props.protection?.unlock, updateBase)

function updateBase() {
  if (!base) return
  const directory = props.protection ? '/library/private/' + props.protection.unlock + '/' : '/library/'
  base.href = directory + props.relativePath.split('/').map(encodeURIComponent).join('/')
}

onUnmounted(() => {
  // During the initial script load, the after callback destroys the detached instance.
  if (baseline !== undefined) editor?.destroy()
  editor = undefined
  base?.remove()
})
</script>

<template>
  <div ref="host" class="note-editor" aria-label="Markdown 编辑器" @input.capture="onNativeInput"
    @click.capture="guardLink" @auxclick.capture="guardLink" />
</template>
