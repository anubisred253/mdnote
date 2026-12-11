import { computed, ref, watch, watchEffect } from 'vue'

const key = 'mdnote.preferences'
const themes = ['light', 'dark', 'system'] as const
const fonts = ['default', 'serif', 'mono'] as const
const widths = ['full', 'reading'] as const
type Preferences = {
  theme: typeof themes[number]
  font: typeof fonts[number]
  width: typeof widths[number]
  size: number
}

const defaults: Preferences = { theme: 'light', font: 'default', width: 'full', size: 15 }

function choice<T extends string>(options: readonly T[], value: unknown, fallback: T) {
  return typeof value === 'string' && options.some(option => option === value) ? value as T : fallback
}

function read(): Preferences {
  try {
    const saved = JSON.parse(localStorage.getItem(key) ?? '{}')
    return {
      theme: choice(themes, saved.theme, defaults.theme),
      font: choice(fonts, saved.font, defaults.font),
      width: choice(widths, saved.width, defaults.width),
      size: Number.isInteger(saved.size) && saved.size >= 12 && saved.size <= 24 ? saved.size : defaults.size,
    }
  } catch { return { ...defaults } }
}

export const preferences = ref(read())
export function resetPreferences() { preferences.value = { ...defaults } }

const media = matchMedia('(prefers-color-scheme: dark)')
const systemDark = ref(media.matches)
media.addEventListener('change', event => { systemDark.value = event.matches })
export const darkTheme = computed(() =>
  preferences.value.theme === 'dark' || (preferences.value.theme === 'system' && systemDark.value),
)

watchEffect(() => {
  const root = document.documentElement
  root.dataset.theme = darkTheme.value ? 'dark' : 'light'
  root.dataset.editorFont = preferences.value.font
  root.dataset.editorWidth = preferences.value.width
  root.style.setProperty('--note-font-size', preferences.value.size + 'px')
})
watch(preferences, value => {
  try { localStorage.setItem(key, JSON.stringify(value)) } catch { /* storage is optional */ }
}, { deep: true, flush: 'sync' })
