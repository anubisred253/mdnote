import { readFile } from 'node:fs/promises'
import { expect, test, type APIRequestContext, type Page } from '@playwright/test'

const source = (page: Page) => page.locator('.note-editor .vditor-ir [contenteditable="true"]').first()
const status = (page: Page) => page.locator('.save-indicator')

async function login(request: APIRequestContext) {
  const bootstrap = await request.get('/api/session')
  const { csrf_token } = await bootstrap.json()
  const result = await request.post('/api/session', {
    headers: { 'X-CSRF-Token': csrf_token },
    data: { username: process.env.MDNOTE_E2E_USER, password: process.env.MDNOTE_E2E_PASSWORD },
  })
  expect(result.ok()).toBeTruthy()
  return { 'X-CSRF-Token': (await result.json()).csrf_token as string }
}

let headers: Awaited<ReturnType<typeof login>>
let session: Awaited<ReturnType<APIRequestContext['storageState']>>
test.beforeAll(async ({ request }) => {
  headers = await login(request)
  session = await request.storageState()
})

async function sample(page: Page, label: string, content = '') {
  await page.context().setStorageState(session)
  async function notebook(name: string, parent_id?: string) {
    const result = await page.request.post('/api/notebooks', { headers, data: { name, parent_id } })
    expect(result.status()).toBe(201)
    return (await result.json()).notebook.id as string
  }

  const origin = await notebook(label)
  const archive = await notebook(label + '归档')
  await notebook('二级目录', archive)
  const result = await page.request.post('/api/notes', {
    headers, data: { notebook_id: origin, title: label + '正文', content },
  })
  expect(result.status()).toBe(201)
  const id = (await result.json()).note.id as string
  await page.goto('/?notebook=' + origin + '&note=' + id)
  await expect(source(page)).toBeVisible()
  return { id, origin, headers, url: page.url() }
}

async function type(page: Page, text: string) {
  await source(page).click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText(text)
}

test('renames the open note in place and preserves pending Markdown edits', async ({ page }) => {
  const { id } = await sample(page, '直接改名', '原始正文。')
  const title = page.locator('.editor-title')
  const edit = title.getByRole('textbox', { name: '笔记标题' })

  await type(page, '尚未保存的修改。')
  await title.getByRole('button', { name: '直接改名正文' }).click()
  await edit.fill('更新后的名称')
  await edit.press('Enter')
  await expect(title.getByRole('heading', { name: '更新后的名称' })).toBeVisible()
  await expect(page.getByRole('button', { name: '打开笔记 更新后的名称' })).toBeVisible()
  await expect(source(page)).toContainText('尚未保存的修改。')

  await title.getByRole('button', { name: '更新后的名称' }).click()
  await edit.fill('取消的名称')
  await edit.press('Escape')
  await expect(title.getByRole('button', { name: '更新后的名称' })).toBeFocused()
  await title.getByRole('button', { name: '更新后的名称' }).click()
  await edit.fill('失焦保存的名称')
  await title.locator('.editor-location').click()
  await expect(title.getByRole('heading', { name: '失焦保存的名称' })).toBeVisible()
  const saved = (await (await page.request.get('/api/notes/' + id)).json()).note
  expect(saved.relative_path).toMatch(/失焦保存的名称\.md$/)
  expect(saved.content).toContain('尚未保存的修改。')
})

test('dismisses notebook and note action menus from the backdrop', async ({ page }) => {
  await sample(page, '菜单关闭')
  const dialog = page.getByRole('dialog')
  for (const name of ['菜单关闭 的笔记本操作', '笔记操作']) {
    await page.getByRole('button', { name, exact: true }).click()
    await expect(dialog).toBeVisible()
    await dialog.click({ position: { x: 4, y: 4 } })
    await expect(dialog).toBeVisible()
    await page.mouse.click(10, 10)
    await expect(dialog).toHaveCount(0)
  }
})

test('keeps the editor caret through a slow shortcut save', async ({ page }) => {
  const { id } = await sample(page, '快捷键焦点', '左右')
  let release = () => {}
  const gate = new Promise<void>(resolve => { release = resolve })
  await page.route('**/api/notes/' + id + '/content', async route => {
    await gate
    await route.continue()
  })

  try {
    await source(page).click()
    await source(page).locator('p').first().evaluate(paragraph => {
      window.getSelection()!.collapse(paragraph.firstChild!, 1)
    })
    await page.keyboard.insertText('初稿')
    await expect(source(page)).toContainText('左初稿右')
    await page.keyboard.press('Control+s')
    await expect(status(page)).toHaveText('保存中')
    await expect(source(page)).toBeFocused()
    await page.keyboard.insertText('续写')
    await expect(source(page)).toContainText('左初稿续写右')
  } finally {
    release()
  }

  await expect(status(page)).toHaveText('已保存')
  await expect(source(page)).toBeFocused()
  await page.keyboard.insertText('继续')
  await expect(source(page)).toContainText('左初稿续写继续右')
  await expect(status(page)).toHaveText('已保存')
})

test('distinguishes code blocks from the editing surface in both themes', async ({ page }) => {
  await sample(page, '代码块配色', '正文\n\n```javascript\nconst answer = 42\n```\n')
  const block = source(page).locator('pre:visible > code').first()
  await expect(block).toBeVisible()
  await expect(block).toHaveCSS('background-color', 'rgb(240, 243, 246)')
  await page.getByRole('button', { name: '设置', exact: true }).click()
  await page.getByRole('combobox', { name: '主题' }).selectOption('dark')
  await page.getByRole('button', { name: '完成', exact: true }).click()
  await expect(block).toHaveCSS('background-color', 'rgb(36, 47, 57)')
})

test('debounces saves, serializes edits made during an in-flight request and commits sustained typing', async ({ page }) => {
  const { id } = await sample(page, '自动保存')
  const requests: { content: string; base_revision: number }[] = []
  let releaseFirst = () => {}
  const gate = new Promise<void>(resolve => { releaseFirst = resolve })
  await page.route('**/api/notes/' + id + '/content', async route => {
    requests.push(route.request().postDataJSON())
    if (requests.length === 1) await gate
    await route.continue()
  })

  try {
    await type(page, '首段。')
    await expect(status(page)).toHaveText('未保存')
    expect(requests).toHaveLength(0)
    await expect.poll(() => requests.length).toBe(1)
    await expect(status(page)).toHaveText('保存中')
    await type(page, '续写。')
    await page.waitForTimeout(1300)
    expect(requests).toHaveLength(1)
  } finally {
    releaseFirst()
  }

  await expect.poll(() => requests.length).toBe(2)
  expect(requests.map(req => req.base_revision)).toEqual([1, 2])
  expect(requests[1].content).toContain('续写。')
  await expect(status(page)).toHaveText('已保存')
  await page.reload()
  await expect(source(page)).toContainText('首段。续写。')

  await source(page).click()
  await page.keyboard.press('Control+End')
  for (let i = 0; i < 14; i++) {
    await page.keyboard.insertText('续')
    await page.waitForTimeout(380)
  }
  // Every gap between edits was shorter than the idle delay.
  expect(requests.length).toBeGreaterThanOrEqual(3)
  await expect(status(page)).toHaveText('已保存')
})

test('retries network failures on demand and saves a conflicted draft as a new note', async ({ page, browser }) => {
  const { id, url } = await sample(page, '重试与冲突')
  let dropped = false
  await page.route('**/api/notes/' + id + '/content', async route => {
    if (!dropped) {
      dropped = true
      await route.abort('internetdisconnected')
    } else {
      await route.continue()
    }
  })
  await type(page, '连接恢复后提交。')
  await expect(status(page)).toHaveText('保存失败')
  await expect(source(page)).toContainText('连接恢复后提交。')
  await page.getByRole('button', { name: '重试保存', exact: true }).click()
  await expect(status(page)).toHaveText('已保存')

  const other = await browser.newPage({ baseURL: new URL(url).origin })
  try {
    await login(other.request)
    await other.goto(url)
    await type(other, '另一端的新正文。')
    await expect(other.locator('.editor-footer')).toContainText('修订 3')
  } finally {
    await other.close()
  }
  await type(page, '要保留的本地草稿。')
  await expect(status(page)).toHaveText('编辑冲突')
  await expect(source(page)).toContainText('要保留的本地草稿。')
  await page.getByRole('button', { name: '另存为新笔记' }).click()
  await page.getByRole('dialog').getByLabel('笔记标题').fill('保留的草稿')
  await page.getByRole('dialog').getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('heading', { name: '保留的草稿', exact: true })).toBeVisible()
  await expect(source(page)).toContainText('要保留的本地草稿。')
  const previous = await page.request.get('/api/notes/' + id)
  expect((await previous.json()).note.content).toContain('另一端的新正文。')
  expect((await previous.json()).note.content).not.toContain('要保留的本地草稿。')
})

test('waits for an in-flight save before switching to the next note', async ({ page }) => {
  const { id, origin, headers } = await sample(page, '切换等待')
  const created = await page.request.post('/api/notes', {
    headers, data: { notebook_id: origin, title: '另一篇笔记', content: '另一篇的正文。' },
  })
  expect(created.status()).toBe(201)
  await page.reload()
  await expect(source(page)).toBeVisible()

  let release = () => {}
  const gate = new Promise<void>(resolve => { release = resolve })
  await page.route('**/api/notes/' + id + '/content', async route => {
    await gate
    await route.continue()
  })

  try {
    await type(page, '切换前写入。')
    await expect(status(page)).toHaveText('保存中')
    await page.getByRole('button', { name: '打开笔记 另一篇笔记' }).click()
    await expect(page.getByRole('heading', { name: '切换等待正文' })).toBeVisible()
  } finally {
    release()
  }

  await expect(page.getByRole('heading', { name: '另一篇笔记' })).toBeVisible()
  await expect(source(page)).toContainText('另一篇的正文。')
  const previous = await page.request.get('/api/notes/' + id)
  expect((await previous.json()).note.content).toContain('切换前写入。')
})

test('inserts pasted images, dropped and chosen files, shows the outline and keeps links after a depth change', async ({ page }) => {
  const { id } = await sample(page, '附件', '# 一级标题\n\n## 二级标题\n\n正文。')
  await page.locator('button[data-type="outline"]').click()
  const outline = page.locator('.note-editor .vditor-outline:visible').first()
  await expect(outline).toContainText('一级标题')
  await expect(outline).toContainText('二级标题')
  await page.locator('button[data-type="outline"]').click()
  await expect(outline).toHaveCount(0)

  const pixels = await readFile(new URL('../../priv/stage0/sample.png', import.meta.url))
  await source(page).click()
  await page.keyboard.press('Control+End')
  await source(page).evaluate((element, bytes) => {
    const data = new DataTransfer()
    data.items.add(new File([new Uint8Array(bytes)], '粘贴图片.png', { type: 'image/png' }))
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }))
  }, [...pixels])

  const image = page.locator('.note-editor img[alt="粘贴图片.png"]:visible').first()
  await expect(image).toBeVisible()
  await expect.poll(() => image.evaluate((element: HTMLImageElement) => element.naturalWidth)).toBe(24)

  await source(page).evaluate(element => {
    const data = new DataTransfer()
    const bounds = element.getBoundingClientRect()
    data.items.add(new File(['drop content'], '拖入附件.txt', { type: 'text/plain' }))
    element.dispatchEvent(new DragEvent('drop', {
      dataTransfer: data, bubbles: true, cancelable: true,
      clientX: bounds.left + 12, clientY: bounds.top + 12,
    }))
  })

  const markdown = async () => (await (await page.request.get('/api/notes/' + id)).json()).note.content as string
  await expect.poll(markdown).toContain('[拖入附件.txt](../../attachments/')
  await page.getByLabel('插入附件', { exact: true }).setInputFiles({
    name: '挑选附件.txt', mimeType: 'text/plain', buffer: Buffer.from('file content'),
  })

  await expect.poll(markdown).toContain('[挑选附件.txt](../../attachments/')
  const imagePath = new URL(await image.evaluate((node: HTMLImageElement) => node.currentSrc)).pathname
  const isolated = await page.context().browser()!.newContext({ baseURL: new URL(page.url()).origin })
  try {
    expect((await isolated.request.get(imagePath)).status()).toBe(401)
  } finally {
    await isolated.close()
  }

  await page.getByRole('button', { name: '笔记操作', exact: true }).click()
  await page.getByRole('dialog').getByRole('button', { name: '移动笔记', exact: true }).click()
  await page.getByRole('dialog').getByLabel('目标笔记本').selectOption({ label: '附件归档 / 二级目录' })
  await page.getByRole('dialog').getByRole('button', { name: '确定', exact: true }).click()
  await expect(page.locator('.editor-location')).toHaveText('附件归档 / 二级目录')
  expect(await markdown()).toContain('![粘贴图片.png](../../../attachments/')
  expect(await markdown()).toContain('[拖入附件.txt](../../../attachments/')
  await page.reload()
  await expect.poll(() => image.evaluate((element: HTMLImageElement) => element.naturalWidth)).toBe(24)
  expect(new URL(await image.evaluate((node: HTMLImageElement) => node.currentSrc)).pathname).toBe(imagePath)
})
