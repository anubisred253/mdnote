import { readFile, writeFile } from 'node:fs/promises'
import { expect, test, type Page } from '@playwright/test'

const roundtripPath = '/stage0/library/notebooks/lab/roundtrip'
const relocatedPath = '/stage0/library/notebooks/archive/lab/relocated'
const attachmentPath = '/stage0/library/attachments/stage0/sample.png'

async function openEditor(page: Page, path = roundtripPath) {
  await page.goto(path)
  await expect(page.getByRole('button', { name: '读取 Markdown' })).toBeEnabled()
}

async function snapshot(page: Page) {
  await page.getByRole('button', { name: '读取 Markdown' }).click()
  return page.getByRole('textbox', { name: 'Markdown 快照' }).inputValue()
}

async function switchMode(page: Page, mode: 'ir' | 'wysiwyg' | 'sv') {
  await page.locator('button[data-type="edit-mode"]').click()
  await page.locator(`button[data-mode="${mode}"]`).click()
  const editorSelector = {
    ir: '.vditor-ir [contenteditable="true"]',
    wysiwyg: '.vditor-wysiwyg [contenteditable="true"]',
    sv: 'textarea.vditor-sv',
  }[mode]
  await expect(page.locator(editorSelector).first()).toBeVisible()
}

function codeBlock(markdown: string, language: string) {
  const lines = markdown.split(/\r?\n/)
  const start = lines.findIndex(line => /^(~{3,}|\x60{3,})/.test(line) && line.endsWith(language))
  expect(start, language).toBeGreaterThanOrEqual(0)
  const closing = lines.findIndex((line, index) => index > start && /^(~{3,}|\x60{3,})$/.test(line))
  expect(closing).toBeGreaterThan(start)
  return lines.slice(start + 1, closing).join('\n')
}

function verifyRoundtrip(markdown: string, original: string) {
  expect(markdown).toMatch(/^# 中文 Markdown 往返/m)
  expect(markdown).toContain('连续中文检索样本')
  expect(markdown).toContain('**粗体**')
  expect(markdown).toMatch(/[*_]斜体[*_]/)
  expect(markdown).toContain('\x60sample_id\x60')
  expect(markdown).toContain('> 引用：保留全角标点。')
  expect(markdown).toMatch(/\|\s*名称\s*\|\s*数量\s*\|/)
  expect(markdown).toMatch(/\|\s*:-+\s*\|\s*-+:\s*\|/)
  expect(markdown).toMatch(/\|\s*苹果\s*\|\s*2\s*\|/)
  expect(markdown).toMatch(
    /^1\. +第一项\n2\. +第二项\n {3}[-*+] +嵌套项目\n {5}[-*+] +\[x\] +已完成\n {5}[-*+] +\[ \] +未完成/im,
  )
  expect(markdown).toContain('[外部文档](https://example.org/markdown?q=mdnote#links)')
  expect(markdown).toContain('![本地示例图](../../attachments/stage0/sample.png)')
  expect(markdown).toContain('[纯文本附件](../../attachments/stage0/sample.txt)')
  expect(markdown).toContain('$a^2+b^2=c^2$')
  expect(markdown).toContain('\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}')
  expect(codeBlock(markdown, 'javascript')).toBe(codeBlock(original, 'javascript'))
  expect(codeBlock(markdown, 'mermaid')).toBe(codeBlock(original, 'mermaid'))
}

test('preserves Markdown semantics through IR → WYSIWYG → SV → IR and reload', async ({ page }, testInfo) => {
  const response = await page.request.get('/api/stage0/fixtures/roundtrip')
  expect(response.ok()).toBeTruthy()
  const { markdown: original } = await response.json()
  await openEditor(page)
  await expect(page.locator('.vditor-ir [contenteditable="true"]').first()).toBeVisible()
  verifyRoundtrip(await snapshot(page), original)

  await switchMode(page, 'wysiwyg')
  verifyRoundtrip(await snapshot(page), original)

  await switchMode(page, 'sv')
  verifyRoundtrip(await snapshot(page), original)
  const source = page.locator('textarea.vditor-sv')
  await source.focus()
  await source.press('Control+End')
  await page.keyboard.insertText('\n\n阶段零保存验证。')
  await switchMode(page, 'ir')

  const saved = await snapshot(page)
  verifyRoundtrip(saved, original)
  expect(saved).toContain('阶段零保存验证。')
  const file = testInfo.outputPath('roundtrip.md')
  await writeFile(file, saved, 'utf8')
  expect(await readFile(file, 'utf8')).toBe(saved)
  await page.getByRole('button', { name: '载入快照' }).click()
  await expect(page.locator('.vditor-ir').getByText('阶段零保存验证。')).toBeVisible()
  expect(await snapshot(page)).toBe(saved)
})

test('keeps relative image and attachment destinations at two notebook depths', async ({ page }) => {
  for (const [path, prefix] of [[roundtripPath, '../../'], [relocatedPath, '../../../']]) {
    await openEditor(page, path)
    for (const mode of ['ir', 'wysiwyg', 'sv'] as const) {
      if (mode !== 'ir') await switchMode(page, mode)
      const image = page.locator('img[alt="本地示例图"]:visible').first()
      await expect(image).toBeVisible()
      await expect.poll(() => image.evaluate((node: HTMLImageElement) => node.naturalWidth)).toBe(24)
      expect(await image.evaluate((node: HTMLImageElement) => new URL(node.currentSrc).pathname))
        .toBe(attachmentPath)
      const markdown = await snapshot(page)
      expect(markdown).toContain(`![本地示例图](${prefix}attachments/stage0/sample.png)`)
      expect(markdown).toContain(`[纯文本附件](${prefix}attachments/stage0/sample.txt)`)
      if (path === relocatedPath) {
        expect(codeBlock(markdown, 'text')).toBe('../../attachments/stage0/sample.png')
      }
      if (mode === 'sv') {
        const attachment = page.locator('.vditor-preview').getByRole('link', { name: '纯文本附件' })
        await expect(attachment).toHaveAttribute('href', `${prefix}attachments/stage0/sample.txt`)
      }
    }
  }
  expect((await page.request.get('/stage0/library/attachments/stage0/sample.txt')).ok()).toBeTruthy()
})

test('loads editor, KaTeX, Mermaid and fonts without external network access', async ({ page, baseURL }) => {
  const local = new Set<string>()
  const external: string[] = []
  const failures: string[] = []
  const origin = new URL(baseURL!).origin

  page.on('response', response => {
    const url = new URL(response.url())
    if (url.origin === origin && response.ok()) local.add(url.pathname)
    if (response.status() >= 400) failures.push(`${response.status()} ${url.pathname}`)
  })
  page.on('pageerror', error => failures.push(error.message))
  page.on('console', message => {
    const text = message.text()
    // Vditor binds its preview code-copy control with inline handlers.
    if (message.type() === 'error' && text.includes('Content Security Policy')
        && !text.startsWith('Executing inline event handler')) {
      failures.push(text)
    }
  })
  await page.route('**/*', async route => {
    if (new URL(route.request().url()).origin !== origin) {
      external.push(route.request().url())
      await route.abort()
    } else {
      await route.continue()
    }
  })

  await openEditor(page)
  await expect(page.locator('#vditor-icon-bold')).toHaveCount(1)
  await switchMode(page, 'sv')
  await expect(page.locator('.vditor-preview .katex').first()).toBeVisible()
  await expect(page.locator('.vditor-preview .language-mermaid svg').first()).toBeVisible()
  await page.evaluate(async () => { await document.fonts.ready })

  for (const path of [
    '/vditor/dist/js/lute/lute.min.js',
    '/vditor/dist/js/i18n/zh_CN.js',
    '/vditor/dist/js/icons/ant.js',
    '/vditor/dist/css/content-theme/light.css',
    '/vditor/dist/js/katex/katex.min.css',
    '/vditor/dist/js/katex/katex.min.js',
    '/vditor/dist/js/mermaid/mermaid.min.js',
    attachmentPath,
  ]) {
    expect(local.has(path), path).toBeTruthy()
  }
  expect([...local].some(path => /^\/assets\/.+\.css$/.test(path))).toBeTruthy()
  expect([...local].some(path => /^\/assets\/.+\.js$/.test(path))).toBeTruthy()
  expect([...local].some(path => /\/vditor\/dist\/js\/katex\/fonts\/.+\.woff2?$/.test(path))).toBeTruthy()
  expect(external).toEqual([])
  expect(failures).toEqual([])
})

test('finds Chinese, English and mixed substrings through Phoenix and SQLite', async ({ page }) => {
  await openEditor(page)
  for (const query of ['研', '研发', '全文', 'phoenix', 'nas内网']) {
    await page.getByRole('searchbox', { name: '关键词' }).fill(query)
    await page.getByRole('button', { name: '搜索', exact: true }).click()
    await expect(page.getByRole('list', { name: '搜索结果' })).toContainText('研发手册 Phoenix')
  }
  await page.getByRole('searchbox', { name: '关键词' }).fill('没有该词的样本')
  await page.getByRole('button', { name: '搜索', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: '没有匹配的样本' })).toBeVisible()
})
