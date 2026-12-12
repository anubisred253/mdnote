import { fileURLToPath } from 'node:url'
import { defineConfig } from '@playwright/test'

const port = process.env.MDNOTE_TEST_PORT ?? '4177'
const baseURL = `http://127.0.0.1:${port}`
const suite = process.env.MDNOTE_E2E_SUITE

export default defineConfig({
  testDir: './tests',
  testMatch: suite === 'stability' ? '**/stage4.spec.ts'
    : suite === 'encryption' ? '**/encryption.spec.ts'
    : suite === 'account' ? '**/account.spec.ts'
    : suite === 'management' ? '**/stage6.spec.ts'
    : suite === 'editing' ? '**/stage3.spec.ts'
      : suite === 'regression' ? '**/stage[02].spec.ts' : undefined,
  outputDir: suite && `./test-results/${suite}`,
  workers: 1,
  use: {
    baseURL,
    channel: process.env.MDNOTE_BROWSER_CHANNEL,
    trace: 'retain-on-failure',
  },
  webServer: {
    command: 'mix phx.server',
    cwd: fileURLToPath(new URL('..', import.meta.url)),
    env: { MIX_ENV: 'dev', PORT: port },
    url: `${baseURL}/healthz`,
    timeout: 60_000,
  },
})
