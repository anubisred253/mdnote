import { ref } from 'vue'
import { api, ApiError, errorMessage, type SearchResult } from './api'

export function useNoteSearch(sessionExpired: () => void) {
  const input = ref('')
  const query = ref('')
  const results = ref<SearchResult[]>([])
  const hasMore = ref(false)
  const skipped = ref(0)
  const pending = ref(false)
  const error = ref('')
  const unavailable = ref(false)
  let requestId = 0

  async function load(next: string, append = false) {
    const id = ++requestId
    pending.value = true
    error.value = ''
    unavailable.value = false

    try {
      const offset = append ? results.value.length : 0
      const report = await api.search(next, offset)
      if (id !== requestId) return
      results.value = append ? [...results.value, ...report.results] : report.results
      hasMore.value = report.has_more
      skipped.value = report.skipped
    } catch (cause) {
      if (id === requestId) reportError(cause)
    } finally {
      if (id === requestId) pending.value = false
    }
  }

  function reportError(cause: unknown) {
    if (cause instanceof ApiError && cause.status === 401) {
      sessionExpired()
      return
    }
    unavailable.value = cause instanceof ApiError && cause.code === 'search_index_unavailable'
    error.value = errorMessage(cause)
  }

  function submit() {
    const next = input.value.trim()
    if (!next) {
      clear()
      return
    }

    if (next !== query.value) {
      results.value = []
      hasMore.value = false
      skipped.value = 0
    }
    query.value = next
    void load(next)
  }

  function refresh() {
    if (query.value) void load(query.value)
  }

  function more() {
    if (!pending.value && hasMore.value) void load(query.value, true)
  }

  function clear() {
    requestId++
    input.value = ''
    query.value = ''
    results.value = []
    hasMore.value = false
    skipped.value = 0
    pending.value = false
    error.value = ''
    unavailable.value = false
  }

  async function rebuild() {
    if (pending.value || !query.value) return
    const id = ++requestId
    pending.value = true
    error.value = ''

    try {
      await api.rebuildSearch()
      if (id === requestId) await load(query.value)
    } catch (cause) {
      if (id === requestId) reportError(cause)
    } finally {
      if (id === requestId) pending.value = false
    }
  }

  return { input, query, results, hasMore, skipped, pending, error, unavailable, submit, refresh, more, clear, rebuild }
}
