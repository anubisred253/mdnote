import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, test, type Page } from '@playwright/test'

async function signIn(page: Page) {
  await page.goto('/')
  await page.getByLabel('账户名').fill(process.env.MDNOTE_E2E_USER!)
  await page.getByLabel('密码').fill(process.env.MDNOTE_E2E_PASSWORD!)
  await page.getByRole('button', { name: '登录', exact: true }).click()
  await expect(page.getByRole('button', { name: '退出登录' })).toBeVisible()
}

async function makeNote(page: Page, name: string, title: string, content: string) {
  const { csrf_token } = await (await page.request.get('/api/session')).json()
  const headers = { 'X-CSRF-Token': csrf_token }
  const folder = await page.request.post('/api/notebooks', { headers, data: { name } })
  expect(folder.status()).toBe(201)
  const { notebook } = await folder.json()
  const response = await page.request.post('/api/notes', {
    headers, data: { notebook_id: notebook.id, title, content },
  })
  expect(response.status()).toBe(201)
  const { note } = await response.json()
  await page.goto('/?notebook=' + notebook.id + '&note=' + note.id)
  await expect(page.getByRole('heading', { name: title, exact: true })).toBeVisible()
  return note
}

test('favorites, restores notes and whole notebooks, and confirms permanent deletion', async ({ page }) => {
  await signIn(page)
  const title = '收藏验收'
  const original = await makeNote(page, '回收测试目录', title, '这篇笔记恢复后仍可检索。')
  await page.getByRole('button', { name: '收藏笔记', exact: true }).click()
  await expect(page.getByRole('button', { name: '取消收藏' })).toHaveAttribute('aria-pressed', 'true')
  await page.getByRole('button', { name: '我的收藏' }).click()
  await page.getByRole('button', { name: '打开笔记 ' + title }).click()
  await page.getByRole('button', { name: '笔记操作', exact: true }).click()
  await page.getByRole('dialog').getByRole('button', { name: '删除笔记', exact: true }).click()
  await expect(page.getByRole('dialog')).toContainText('移入回收站')
  await page.getByRole('button', { name: '确认删除' }).click()
  await expect(page.getByRole('button', { name: '打开笔记 ' + title })).toHaveCount(0)
  await page.getByRole('button', { name: '回收站', exact: true }).click()
  await page.getByRole('button', { name: '恢复 ' + title }).click()
  await page.getByLabel('恢复名称').fill('恢复的收藏')
  await page.getByRole('button', { name: '确定', exact: true }).click()
  await expect(page.getByText('回收站是空的。')).toBeVisible()
  await page.getByRole('button', { name: '我的收藏' }).click()
  await page.getByRole('button', { name: '打开笔记 恢复的收藏' }).click()
  await expect.poll(() => new URL(page.url()).searchParams.get('note')).toBe(original.id)
  await expect(page.locator('.editor-footer')).toContainText('修订 2')
  await page.getByRole('button', { name: '取消收藏' }).click()
  await expect(page.getByRole('button', { name: '打开笔记 恢复的收藏' })).toHaveCount(0)

  const book = page.getByRole('button', { name: '回收测试目录 的笔记本操作' })
  await book.click()
  await page.getByRole('button', { name: '删除笔记本', exact: true }).click()
  await expect(page.getByRole('dialog')).toContainText('子笔记本')
  await page.getByRole('button', { name: '确认删除' }).click()
  await expect(book).toHaveCount(0)
  await page.getByRole('button', { name: '回收站', exact: true }).click()
  await expect(page.getByText('笔记本 · 1 篇笔记')).toBeVisible()
  await page.getByRole('button', { name: '恢复 回收测试目录' }).click()
  await page.getByRole('button', { name: '确定', exact: true }).click()
  await expect(book).toBeVisible()
  await book.click()
  await page.getByRole('button', { name: '删除笔记本', exact: true }).click()
  await page.getByRole('button', { name: '确认删除' }).click()
  await page.getByRole('button', { name: '彻底删除 回收测试目录' }).click()
  await expect(page.getByRole('dialog')).toContainText('此操作无法撤销')
  await page.getByRole('button', { name: '确认删除' }).click()
  await expect(page.getByText('回收站是空的。')).toBeVisible()
  expect((await page.request.get('/api/notes/' + original.id)).status()).toBe(404)
})

test('imports a directory with a referenced image and downloads ZIP and plain Markdown', async ({ page }, testInfo) => {
  const directory = testInfo.outputPath('Markdown测试目录')
  await mkdir(join(directory, '章节'), { recursive: true })
  await mkdir(join(directory, '素材'), { recursive: true })
  await writeFile(join(directory, '章节', '旅行记录.md'), '# 照片\n\n![导入图片](../素材/照片.png)\n')
  await writeFile(join(directory, '素材', '照片.png'), await readFile(new URL('../../priv/stage0/sample.png', import.meta.url)))
  await signIn(page)
  await page.getByRole('button', { name: '导入 Markdown' }).click()
  await page.getByLabel('选择目录').setInputFiles(directory)
  await expect(page.getByText('已选择 2 个文件。')).toBeVisible()
  await page.getByRole('button', { name: '导入', exact: true }).click()
  await expect(page.getByText('已导入 1 篇笔记、1 个附件。')).toBeVisible()
  await page.getByRole('button', { name: '章节', exact: true }).click()
  await page.getByRole('button', { name: '打开笔记 旅行记录' }).click()
  await expect.poll(() => page.locator('.vditor-ir img[alt="导入图片"]').evaluateAll(images =>
    images.some(image => (image as HTMLImageElement).naturalWidth > 0))).toBe(true)
  await page.getByRole('button', { name: '笔记操作', exact: true }).click()
  const zipDownload = page.waitForEvent('download')
  await page.getByRole('button', { name: '导出 Markdown', exact: true }).click()
  const zip = await zipDownload
  expect(zip.suggestedFilename()).toBe('旅行记录.zip')
  expect((await readFile(await zip.path())).subarray(0, 4)).toEqual(Buffer.from([80, 75, 3, 4]))

  const markdown = '# 独立笔记\r\n\r\n原样保存。\r\n'
  await page.getByRole('button', { name: '导入 Markdown' }).click()
  await page.getByLabel('选择 Markdown 文件').setInputFiles({
    name: '单篇导入.md', mimeType: 'text/markdown', buffer: Buffer.from(markdown),
  })
  await page.getByRole('combobox', { name: '导入到', exact: true }).selectOption('')
  await page.getByRole('button', { name: '导入', exact: true }).click()
  await page.getByRole('button', { name: '打开笔记 单篇导入' }).click()
  await page.getByRole('button', { name: '笔记操作', exact: true }).click()
  const rawDownload = page.waitForEvent('download')
  await page.getByRole('button', { name: '导出 Markdown', exact: true }).click()
  const raw = await rawDownload
  expect(raw.suggestedFilename()).toBe('单篇导入.md')
  expect(await readFile(await raw.path(), 'utf8')).toBe(markdown)
})

test('applies local editor appearance without losing changes and restores preferences on reload', async ({ page }) => {
  await signIn(page)
  await makeNote(page, '设置测试目录', '编辑器设置验收', '预设正文。')
  const editor = page.locator('.note-editor .vditor-ir [contenteditable="true"]').first()
  await expect(editor).toContainText('预设正文。')
  await editor.click()
  await editor.press('End')
  await page.keyboard.insertText('保留的修改')
  await page.getByRole('button', { name: '设置', exact: true }).click()
  await page.getByRole('combobox', { name: '主题' }).selectOption('dark')
  await page.getByRole('combobox', { name: '正文字体' }).selectOption('mono')
  await page.getByRole('combobox', { name: '正文字号' }).selectOption('20')
  await page.getByRole('combobox', { name: '正文宽度' }).selectOption('reading')
  await page.getByRole('button', { name: '完成', exact: true }).click()
  await expect(editor).toContainText('保留的修改')
  await expect(page.locator('.note-editor')).toHaveClass(/vditor--dark/)
  await expect(editor).toHaveCSS('font-size', '20px')
  await expect(editor).toHaveCSS('max-width', '760px')
  await expect(page.locator('.editor-footer')).toContainText('修订 2')
  await page.reload()
  await expect(editor).toContainText('保留的修改')
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await expect(editor).toHaveCSS('font-size', '20px')
  await page.getByRole('button', { name: '设置', exact: true }).click()
  await expect(page.getByRole('combobox', { name: '正文字体' })).toHaveValue('mono')
  await page.getByRole('button', { name: '恢复默认' }).click()
  await page.getByRole('button', { name: '完成', exact: true }).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
  await expect(editor).toHaveCSS('font-size', '15px')
})
