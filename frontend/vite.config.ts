import { fileURLToPath } from 'node:url'
import vue from '@vitejs/plugin-vue'
import { defineConfig } from 'vite'

const phoenix = process.env.MDNOTE_BACKEND_URL ?? 'http://127.0.0.1:4000'

export default defineConfig({
  plugins: [vue()],
  build: {
    outDir: fileURLToPath(new URL('../priv/static', import.meta.url)),
    emptyOutDir: true,
  },
  server: {
    host: '127.0.0.1',
    proxy: {
      '/api': phoenix,
      '/healthz': phoenix,
      '/library/attachments': phoenix,
      '/stage0/library/attachments': phoenix,
    },
  },
})
