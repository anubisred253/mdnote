import { expect, test, type Page } from '@playwright/test'

const editor = (page: Page) => page.locator('.note-editor .vditor-ir [contenteditable="true"]').first()

async function authenticate(page: Page) {
  const response = await page.request.get('/api/session')
  const session = await response.json()
  const login = await page.request.post('/api/session', {
    headers: { 'X-CSRF-Token': session.csrf_token },
    data: { username: process.env.MDNOTE_E2E_USER, password: process.env.MDNOTE_E2E_PASSWORD },
  })
  expect(login.ok()).toBeTruthy()
  return { 'X-CSRF-Token': (await login.json()).csrf_token as string }
}

async function makeNote(page: Page, folder: string, title: string, content: string) {
  const headers = await authenticate(page)
  const createdFolder = await page.request.post('/api/notebooks', { headers, data: { name: folder } })
  expect(createdFolder.status()).toBe(201)
  const notebook = (await createdFolder.json()).notebook.id as string
  const createdNote = await page.request.post('/api/notes', {
    headers, data: { notebook_id: notebook, title, content },
  })
  expect(createdNote.status()).toBe(201)
  return { notebook, id: (await createdNote.json()).note.id as string }
}

async function search(page: Page, q: string) {
  await page.getByRole('searchbox', { name: '全文检索' }).fill(q)
  await page.getByRole('searchbox', { name: '全文检索' }).press('Enter')
}

test('searches real Chinese and English Markdown on mobile and locates the note in its notebook',
  async ({ browser, baseURL }) => {
    const context = await browser.newContext({ baseURL, viewport: { width: 390, height: 780 }, isMobile: true, hasTouch: true })
    try {
      const page = await context.newPage()
      const { notebook, id } = await makeNote(page, '移动端技术库', '部署手册', '连续中文测试和 Phoenix 部署信息。')
      await page.goto('/')
      await search(page, '中文测试 pHOENIX')

      const list = page.getByRole('region', { name: '笔记列表' })
      await expect(list.getByRole('heading', { name: '搜索结果' })).toBeVisible()
      const row = await list.getByRole('button', { name: '打开笔记 部署手册' })
      await expect(row).toContainText('移动端技术库')
      await expect(row).toContainText('连续中文测试')
      await row.tap()
      await expect(editor(page)).toContainText('Phoenix 部署信息')
      await expect(list).toBeHidden()
      await expect(page.locator('.editor-location')).toHaveText('移动端技术库')
      expect(new URL(page.url()).searchParams.get('notebook')).toBe(notebook)
      expect(new URL(page.url()).searchParams.get('note')).toBe(id)
      expect(new URL(page.url()).searchParams.get('q')).toBeNull()

      await page.getByRole('button', { name: '‹ 笔记', exact: true }).tap()
      await expect(list.getByRole('heading', { name: '搜索结果' })).toBeVisible()
      await page.getByRole('button', { name: '清除搜索' }).tap()
      await expect(list.getByRole('heading', { name: '移动端技术库' })).toBeVisible()
      await expect(list.getByRole('button', { name: '打开笔记 部署手册' })).toBeVisible()
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBeTruthy()
    } finally {
      await context.close()
    }
  })

test('rebuilds an unavailable index and keeps offline changes until the connection returns', async ({ page }) => {
  const { notebook, id } = await makeNote(page, '稳定性', '恢复验证', '可重建检索词。')
  await page.goto('/?notebook=' + notebook + '&note=' + id)
  await expect(editor(page)).toBeVisible()

  await page.route('**/api/search?*', route => route.fulfill({
    status: 503,
    json: { error: 'search_index_unavailable' },
  }), { times: 1 })
  await search(page, '可重建')
  await expect(page.getByRole('alert').filter({ hasText: '检索索引暂不可用' })).toBeVisible()
  await expect(editor(page)).toContainText('可重建检索词')
  await page.getByRole('button', { name: '重建索引' }).click()
  await expect(page.getByRole('button', { name: '打开笔记 恢复验证' })).toBeVisible()

  await page.context().setOffline(true)
  try {
    await expect(page.getByRole('status').filter({ hasText: '网络已断开' })).toBeVisible()
    await editor(page).click()
    await page.keyboard.press('Control+End')
    await page.keyboard.insertText('离线续写。')
    await expect(page.locator('.save-indicator')).toHaveText('离线待保存')
    await expect(editor(page)).toContainText('离线续写。')
  } finally {
    await page.context().setOffline(false)
  }

  await expect(page.locator('.save-indicator')).toHaveText('已保存')
  await expect(page.locator('.editor-footer')).toContainText('修订 2')
  await search(page, '离线续写')
  await expect(page.getByRole('button', { name: '打开笔记 恢复验证' })).toBeVisible()

  await page.route('**/api/notes/' + id + '/content', async route => {
    const committed = await route.fetch()
    expect(committed.ok()).toBeTruthy()
    await route.fulfill({ status: 503, json: { error: 'search_index_unavailable' } })
  }, { times: 1 })
  await editor(page).click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('索引恢复见证。')
  await expect(page.getByRole('alert').filter({ hasText: '正文可能已经写入' })).toBeVisible()
  await page.getByRole('button', { name: '重建索引' }).click()
  await expect(page.locator('.save-indicator')).toHaveText('已保存')
  await expect(page.locator('.editor-footer')).toContainText('修订 3')
  await expect(editor(page)).toContainText('索引恢复见证。')
})

test('keeps rendered documents within their browser security policy', async ({ page }) => {
  const content = [
    '# 渲染安全',
    '',
    '[普通链接](https://example.invalid/doc) [无效链接](javascript:void%280%29)',
    '',
    '![远程图片](https://external.invalid/image.png)',
    '',
    '<iframe src="https://external.invalid/embed"></iframe>',
    '',
    '~~~text',
    '可复制的代码示例',
    '~~~',
    '',
    '~~~mermaid',
    '---',
    'config:',
    '  securityLevel: loose',
    '  htmlLabels: true',
    '---',
    'flowchart TB',
    '  A["<b>标签</b>"] --> B[结束]',
    '  click A "https://external.invalid/graph"',
    '~~~',
  ].join('\n')

  const attempts: string[] = []
  await page.route('https://external.invalid/**', route => {
    attempts.push(route.request().url())
    return route.abort()
  })

  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'clipboard', {
      value: { async writeText(text: string) { document.documentElement.dataset.testCopied = text } },
    })
  })

  const { notebook, id } = await makeNote(page, '安全回归', '渲染策略', content)
  await page.goto('/?notebook=' + notebook + '&note=' + id)
  await expect(editor(page)).toBeVisible()
  await page.locator('button[data-type="edit-mode"]').click()
  await page.locator('button[data-mode="sv"]').click()

  const preview = page.locator('.note-editor .vditor-preview')
  const valid = preview.getByRole('link', { name: '普通链接' })
  await expect(valid).toHaveAttribute('href', 'https://example.invalid/doc')
  const invalid = preview.locator('a').filter({ hasText: '无效链接' })
  for (const link of await invalid.all()) {
    const href = await link.getAttribute('href')
    expect(href ?? '').not.toMatch(/^javascript:/i)
  }

  const graph = preview.locator('.language-mermaid svg').first()
  await expect(graph).toBeVisible()
  const config = await page.evaluate(() => {
    const mermaid = (globalThis as typeof globalThis & {
      mermaid: { mermaidAPI: { getConfig(): { securityLevel: string; htmlLabels: boolean } } }
    }).mermaid
    return mermaid.mermaidAPI.getConfig()
  })
  expect(config.securityLevel).toBe('strict')
  expect(config.htmlLabels).toBe(false)
  expect(await graph.evaluate(element => element.outerHTML)).not.toContain('external.invalid/graph')
  expect(page.frames().some(frame => frame.url().includes('external.invalid'))).toBe(false)
  expect(attempts).toEqual([])

  const copy = preview.locator('.vditor-copy [role="button"]').first()
  await expect(copy).toBeVisible()
  await copy.press('Enter')
  await expect(copy).toHaveAttribute('aria-label', '已复制')
  await expect(page.locator('html')).toHaveAttribute('data-test-copied', '可复制的代码示例')
})
