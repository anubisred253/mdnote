import { spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtemp, realpath, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const temp = await realpath(tmpdir())
const repo = fileURLToPath(new URL('../../', import.meta.url))
const frontend = fileURLToPath(new URL('../', import.meta.url))
const playwright = fileURLToPath(new URL('../node_modules/@playwright/test/cli.js', import.meta.url))

function run(program, args, options) {
  return new Promise((resolve, reject) => {
    const child = spawn(program, args, { stdio: 'inherit', windowsHide: true, ...options })
    child.on('error', reject)
    child.on('close', code => code === 0 ? resolve() : reject(new Error(program + ' exited with ' + code)))
  })
}

async function suite(name, args) {
  const directory = await mkdtemp(join(temp, 'mdnote-browser-'))
  const env = {
    ...process.env,
    MIX_ENV: 'dev',
    DATA_DIR: join(directory, 'library'),
    DATABASE_PATH: join(directory, 'test.sqlite3'),
    MDNOTE_E2E_SUITE: name,
    MDNOTE_E2E_USER: 'browser-test',
    MDNOTE_E2E_PASSWORD: randomBytes(24).toString('hex'),
  }

  try {
    const windows = process.platform === 'win32'
    const mix = (args, extra = {}) => run(
      windows ? 'cmd.exe' : 'mix',
      windows ? ['/d', '/c', 'mix.bat', ...args] : args,
      { cwd: repo, env: { ...env, ...extra } },
    )
    await mix(['ecto.create'])
    await mix(['ecto.migrate', '--pool-size', '1'])
    if (name === 'regression') await mix(['run', 'priv/repo/stage0_seed.exs'])
    await mix(['mdnote.create_user', env.MDNOTE_E2E_USER], { MDNOTE_INITIAL_PASSWORD: env.MDNOTE_E2E_PASSWORD })
    await run(process.execPath, [playwright, 'test', ...args], { cwd: frontend, env })
  } finally {
    const target = await realpath(directory)
    if (dirname(target) !== temp || !basename(target).startsWith('mdnote-browser-')) {
      throw new Error('Unexpected browser test directory')
    }
    await rm(target, { recursive: true, force: true, maxRetries: 8, retryDelay: 150 })
  }
}

try {
  const args = process.argv.slice(2)
  const modes = ['editing', 'stability', 'management', 'encryption', 'account']
  const selected = modes.filter(mode => args.includes('--' + mode + '-only'))
  const options = args.filter(arg => !modes.some(mode => arg === '--' + mode + '-only'))
  for (const name of selected.length ? selected : ['regression', ...modes]) await suite(name, options)
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
