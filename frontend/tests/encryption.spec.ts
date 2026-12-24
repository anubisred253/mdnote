import { readFile } from 'node:fs/promises'
import { expect, test } from '@playwright/test'

test('encrypts a diary and its images, relocks across navigation, and exports only with permission', async ({ page }) => {
  const password = '纸舟穿过晨雾'
  const secret = '隐秘长日志标记'
  await page.goto('/')
  await page.getByLabel('账户名').fill(process.env.MDNOTE_E2E_USER!)
  const loginPassword = page.getByLabel('密码', { exact: true })
  await expect(loginPassword).toHaveAttribute('autocomplete', 'current-password')
  await loginPassword.fill(process.env.MDNOTE_E2E_PASSWORD!)
  await page.getByRole('button', { name: '登录', exact: true }).click()
  await expect(page.getByRole('button', { name: '退出登录' })).toBeVisible()

  const { csrf_token } = await (await page.request.get('/api/session')).json()
  const headers = { 'X-CSRF-Token': csrf_token }
  const { notebook } = await (await page.request.post('/api/notebooks', { headers, data: { name: '测试日记本' } })).json()
  const { attachment } = await (await page.request.post('/api/attachments', {
    headers,
    multipart: {
      file: {
        name: '私密图.png', mimeType: 'image/png',
        buffer: await readFile(new URL('../../priv/stage0/sample.png', import.meta.url)),
      },
    },
  })).json()
  const { note } = await (await page.request.post('/api/notes', {
    headers, data: {
      notebook_id: notebook.id, title: '私密日记',
      content: secret + '\n\n![日记插图](../../' + attachment.relative_path + ')',
    },
  })).json()
  const another = await page.request.post('/api/notes', {
    headers, data: { notebook_id: notebook.id, title: '普通笔记', content: '可检索的普通正文' },
  })
  expect(another.status()).toBe(201)

  const url = '/?notebook=' + notebook.id + '&note=' + note.id
  await page.goto(url)
  const editor = page.locator('.note-editor .vditor-ir [contenteditable="true"]').first()
  const operations = page.getByRole('button', { name: '笔记操作', exact: true })
  const dialog = page.getByRole('dialog')
  const editorPanel = page.getByRole('region', { name: '正文编辑区' })
  const unlockInput = editorPanel.getByLabel('笔记密码')
  const unlockButton = editorPanel.getByRole('button', { name: '解锁笔记' })
  await expect(editor).toContainText(secret)
  await operations.click()
  await dialog.getByRole('button', { name: '加密笔记', exact: true }).click()
  await dialog.getByLabel('笔记密码', { exact: true }).fill('纸舟穿过晨')
  await dialog.getByLabel('确认密码', { exact: true }).fill('纸舟穿过晨')
  await expect(dialog.getByRole('button', { name: '加密笔记' })).toBeDisabled()
  await dialog.getByLabel('笔记密码', { exact: true }).fill(password)
  await dialog.getByLabel('确认密码', { exact: true }).fill(password + 'x')
  await expect(dialog.getByRole('button', { name: '加密笔记' })).toBeDisabled()
  await dialog.getByLabel('确认密码', { exact: true }).fill(password)
  await dialog.getByRole('button', { name: '加密笔记' }).click()
  await expect(page.getByText('这篇笔记已加密')).toBeVisible()
  await expect(editor).toHaveCount(0)

  const locked = (await (await page.request.get('/api/notes/' + note.id)).json()).note
  expect(locked).not.toHaveProperty('content')
  expect(locked.excerpt).toBe('')
  expect((await page.request.get('/api/attachments/' + attachment.id)).status()).toBe(404)
  expect((await page.request.get('/api/export?note_id=' + note.id)).status()).toBe(423)
  const assetSearch = async (query: string) =>
    (await (await page.request.get('/api/search', { params: { q: query } })).json()).search.results
  expect(await assetSearch(secret)).toEqual([])
  expect(await assetSearch('私密日记')).toEqual([expect.objectContaining({ id: note.id, encrypted: true, excerpt: '' })])
  const bulk = await page.request.get('/api/export')
  expect(bulk.status()).toBe(200)
  expect(bulk.headers()['x-mdnote-skipped-encrypted']).toBe('1')

  await expect(dialog).toHaveCount(0)
  await expect(editorPanel.locator('form')).toHaveAttribute('autocomplete', 'off')
  await expect(unlockInput).toHaveAttribute('autocomplete', 'new-password')
  await expect(unlockInput).toHaveValue('')
  await unlockInput.fill('this password is incorrect')
  await unlockButton.click()
  await expect(editorPanel.getByRole('alert')).toHaveText('笔记密码有误。')
  await expect(unlockInput).toHaveValue('')
  await expect(unlockInput).toBeFocused()
  async function unlock() {
    await expect(unlockInput).toBeVisible()
    await expect(dialog).toHaveCount(0)
    await unlockInput.fill(password)
    await unlockInput.press('Enter')
    await expect(editor).toContainText(secret)
  }
  await unlock()
  const image = editor.getByAltText('日记插图').first()
  await expect.poll(() => image.evaluate((node: HTMLImageElement) => node.naturalWidth)).toBe(24)
  const privateUrl = await image.evaluate((node: HTMLImageElement) => node.currentSrc)
  expect(new URL(privateUrl).pathname).toContain('/library/private/')

  await editor.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('加密后续写')
  await page.route('**/api/notes/' + note.id + '/content', route =>
    route.fulfill({ status: 423, json: { error: 'note_locked' } }), { times: 1 })
  await page.keyboard.press('Control+s')
  await expect(unlockInput).toBeVisible()
  await expect(editor).toBeHidden()
  await unlock()
  await expect(editor).toContainText('加密后续写')
  await expect(page.locator('.save-indicator')).toHaveText('已保存')
  await page.getByLabel('插入附件', { exact: true }).setInputFiles({
    name: '加密后附件.txt', mimeType: 'text/plain', buffer: Buffer.from('another-private-attachment'),
  })
  await expect(editor).toContainText('加密后附件.txt')
  await expect(page.locator('.save-indicator')).toHaveText('已保存')

  await operations.click()
  await dialog.getByRole('button', { name: '导出 Markdown' }).click()
  const download = page.waitForEvent('download')
  await dialog.getByRole('button', { name: '导出明文' }).click()
  expect((await download).suggestedFilename()).toBe('私密日记.zip')
  await page.getByRole('button', { name: '打开笔记 普通笔记' }).click()
  await expect(editor).toContainText('可检索的普通正文')
  await expect.poll(async () => (await page.request.get(privateUrl)).status()).toBe(404)

  await page.getByRole('button', { name: '打开笔记 私密日记' }).click()
  await expect(unlockInput).toBeVisible()
  await expect(dialog).toHaveCount(0)
  await expect(editor).toHaveCount(0)
  await unlockInput.fill(password)
  await unlockButton.click()
  await expect(editor).toContainText('加密后续写')
  await page.reload()
  await unlock()
  const other = await page.context().newPage()
  try {
    await other.goto(url)
    await expect(other.getByLabel('笔记密码')).toBeVisible()
    await expect(other.getByRole('dialog')).toHaveCount(0)
    await expect(other.locator('.note-editor')).toHaveCount(0)
  } finally {
    await other.close()
  }
  await page.setViewportSize({ width: 390, height: 800 })
  await page.getByRole('button', { name: '‹ 笔记', exact: true }).click()
  await page.getByRole('button', { name: '打开笔记 私密日记' }).click()
  await expect(unlockInput).toHaveValue('')
  await unlock()
  await operations.click()
  await dialog.getByRole('button', { name: '取消加密', exact: true }).click()
  await dialog.getByLabel('笔记密码').fill(password)
  await dialog.getByRole('button', { name: '取消加密', exact: true }).click()
  await expect(page.getByText('已取消加密。')).toBeVisible()
  await expect(editor).toContainText(secret)
  expect(await assetSearch(secret)).toEqual([expect.objectContaining({ id: note.id, encrypted: false })])
  expect((await page.request.get('/api/attachments/' + attachment.id)).status()).toBe(200)
  await page.reload()
  await expect(editor).toContainText(secret)
  await expect(dialog).toHaveCount(0)
})
