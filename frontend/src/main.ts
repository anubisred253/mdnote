import { createApp } from 'vue'

if (location.pathname === '/stage0' || location.pathname.startsWith('/stage0/library/notebooks/')) {
  const { default: Stage0Lab } = await import('./Stage0Lab.vue')
  createApp(Stage0Lab).mount('#app')
} else {
  const { default: App } = await import('./App.vue')
  createApp(App).mount('#app')
}
