<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'
import Vditor from 'vditor'
import 'vditor/dist/index.css'
import './stage0.css'

interface Fixture {
  id: string
  title: string
  path: string
}

interface SearchResult {
  id: string
  title: string
}

const host = ref<HTMLDivElement>()
const fixtures = ref<Fixture[]>([])
const activeFixture = ref<Fixture>()
const ready = ref(false)
const error = ref('')
const snapshot = ref('')
const query = ref('')
const searchResults = ref<SearchResult[] | null>(null)
const searchError = ref('')
const searching = ref(false)
let editor: Vditor | undefined

async function readJson<T>(path: string): Promise<T> {
  const response = await fetch(path)
  if (!response.ok) throw new Error(`HTTP ${response.status}`)
  return response.json() as Promise<T>
}

onMounted(async () => {
  try {
    const catalog = await readJson<{ fixtures: Fixture[] }>('/api/stage0/fixtures')
    fixtures.value = catalog.fixtures
    const fixture = catalog.fixtures.find(({ path }) => path === window.location.pathname)
      ?? catalog.fixtures[0]
    if (!fixture) throw new Error('找不到测试样本')
    const { markdown } = await readJson<{ markdown: string }>(`/api/stage0/fixtures/${fixture.id}`)
    activeFixture.value = fixture

    // Set the document URL before Vditor creates resource elements. The browser
    // resolves relative URLs while getValue() can return the source destinations.
    if (window.location.pathname !== fixture.path) {
      window.history.replaceState(null, '', fixture.path)
    }

    if (!host.value) return
    editor = new Vditor(host.value, {
      value: markdown,
      cdn: `${window.location.origin}/vditor`,
      lang: 'zh_CN',
      mode: 'ir',
      minHeight: 420,
      height: 520,
      cache: { enable: false },
      toolbar: ['headings', 'bold', 'italic', 'list', 'check', 'link', 'table',
        'code', 'undo', 'redo', 'outline', 'edit-mode'],
      preview: {
        markdown: { sanitize: true },
        math: { engine: 'KaTeX' },
      },
      after: () => { ready.value = true },
    })
  } catch (cause) {
    error.value = `样本加载失败（${cause instanceof Error ? cause.message : String(cause)}）`
  }
})

onUnmounted(() => editor?.destroy())

function captureMarkdown() {
  if (editor) snapshot.value = editor.getValue()
}

function restoreMarkdown() {
  if (editor && snapshot.value) editor.setValue(snapshot.value, true)
}

async function search() {
  searching.value = true
  searchError.value = ''
  searchResults.value = null
  try {
    const params = new URLSearchParams({ q: query.value })
    const { results } = await readJson<{ results: SearchResult[] }>(`/api/stage0/search?${params}`)
    searchResults.value = results
  } catch (cause) {
    searchError.value = `搜索失败（${cause instanceof Error ? cause.message : String(cause)}）`
  } finally {
    searching.value = false
  }
}
</script>

<template>
  <main class="stage">
    <h1>MDNote 阶段 0</h1>
    <nav aria-label="编辑样本">
      <a v-for="fixture in fixtures" :key="fixture.id" :href="fixture.path"
        :aria-current="activeFixture?.id === fixture.id ? 'page' : undefined">
        {{ fixture.title }}
      </a>
    </nav>
    <p v-if="error" role="alert">{{ error }}</p>
    <div ref="host" aria-label="Markdown 编辑器"></div>

    <section class="snapshot" aria-labelledby="snapshot-label">
      <div class="snapshot-actions">
        <label id="snapshot-label" for="markdown-output">Markdown 快照</label>
        <button type="button" :disabled="!ready" @click="captureMarkdown">读取 Markdown</button>
        <button type="button" :disabled="!ready || !snapshot" @click="restoreMarkdown">载入快照</button>
      </div>
      <textarea id="markdown-output" v-model="snapshot" rows="6" readonly></textarea>
    </section>

    <section class="search" aria-labelledby="search-heading">
      <h2 id="search-heading">样本搜索</h2>
      <form @submit.prevent="search">
        <label for="search-query">关键词</label>
        <input id="search-query" v-model="query" type="search" maxlength="256">
        <button :disabled="searching">搜索</button>
      </form>
      <p v-if="searchError" role="alert">{{ searchError }}</p>
      <template v-if="searchResults !== null">
        <p v-if="searchResults.length === 0" role="status">没有匹配的样本</p>
        <ul v-else aria-label="搜索结果">
          <li v-for="result in searchResults" :key="result.id">{{ result.title }}</li>
        </ul>
      </template>
    </section>
  </main>
</template>
