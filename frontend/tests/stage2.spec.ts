import { expect, test, type Page } from '@playwright/test'

const user = process.env.MDNOTE_E2E_USER!
const password = process.env.MDNOTE_E2E_PASSWORD!
const editor = (page: Page) => page.locator('.note-editor .vditor-ir [contenteditable="true"]').first()

async function login(page: Page, wrongPassword?: string) {
  await page.getByLabel('账户名').fill(user)
  await page.getByLabel('密码').fill(wrongPassword ?? password)
  await page.getByRole('button', { name: '登录', exact: true }).click()
  if (!wrongPassword) await expect(page.getByRole('button', { name: '退出登录' })).toBeVisible()
}

async function newBook(page: Page, name: string, parent?: string) {
  await page.getByRole('button', { name: '新建笔记本', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: '新建笔记本' })
  await dialog.getByLabel('笔记本名称').fill(name)
  await dialog.getByLabel('上级目录').selectOption({ label: parent ?? '根目录' })
  await dialog.getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('heading', { name, exact: true })).toBeVisible()
}

async function newNote(page: Page, title: string) {
  await page.getByRole('button', { name: '新建笔记', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: '新建笔记' })
  await dialog.getByLabel('笔记标题').fill(title)
  await dialog.getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('heading', { name: title, exact: true })).toBeVisible()
  await expect(editor(page)).toBeVisible()
}

async function noteAction(page: Page, action: string) {
  await page.getByRole('button', { name: '笔记操作', exact: true }).click()
  await page.getByRole('dialog').getByRole('button', { name: action, exact: true }).click()
}

async function putText(page: Page, text: string) {
  await editor(page).click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText(text)
  await expect(page.getByRole('status').filter({ hasText: '未保存' })).toBeVisible()
}

test('protects the workspace, logs in and restores the session on reload', async ({ page }) => {
  await page.goto('/')
  await expect(page).toHaveURL(/\/login$/)
  await expect(page.getByRole('heading', { name: '登录笔记库' })).toBeVisible()
  await expect(page.locator('link[rel="icon"]')).toHaveAttribute('href', '/favicon.ico')
  const icon = await page.request.get('/favicon.ico')
  expect(icon.status()).toBe(200)
  expect((await icon.body()).subarray(0, 4)).toEqual(Buffer.from([0, 0, 1, 0]))
  expect((await page.request.get('/api/notebooks')).status()).toBe(401)

  await login(page, 'invalid-password')
  await expect(page.getByRole('alert')).toContainText('账户名或密码有误')
  await login(page)
  await expect(page.getByRole('complementary', { name: '笔记本' })).toBeVisible()
  await expect(page.getByRole('region', { name: '笔记列表' })).toBeVisible()
  await expect(page.getByRole('region', { name: '正文编辑区' })).toBeVisible()
  const columns = await page.locator('.panels > .panel').evaluateAll(panels =>
    panels.map(panel => panel.getBoundingClientRect().left))
  expect(columns).toHaveLength(3)
  expect(columns[0]).toBeLessThan(columns[1])
  expect(columns[1]).toBeLessThan(columns[2])

  const separator = page.getByRole('separator', { name: '调整笔记本栏宽' })
  await separator.press('ArrowRight')
  await expect(separator).toHaveAttribute('aria-valuenow', '236')
  await page.reload()
  await expect(separator).toHaveAttribute('aria-valuenow', '236')
  await page.getByRole('button', { name: '退出登录' }).click()
  await expect(page).toHaveURL(/\/login$/)
  expect((await page.request.get('/api/notes')).status()).toBe(401)
})

test('manages real notebooks and notes, confirming what happens to a draft on switch', async ({ page }) => {
  await page.goto('/login')
  await login(page)
  await newBook(page, '项目资料')
  await newBook(page, '会议', '项目资料')
  await newBook(page, '已归档')
  await page.getByRole('button', { name: '会议', exact: true }).click()
  const meetings = page.getByRole('button', { name: '会议', exact: true })
  const archive = page.getByRole('button', { name: '已归档', exact: true })
  await expect(meetings).toContainText('会议（0）')
  await newNote(page, '会议记录')
  await expect(meetings).toContainText('会议（1）')
  await expect(page.getByRole('button', { name: '项目资料', exact: true })).toContainText('项目资料（0）')
  await putText(page, '已确认的会议内容。')
  await page.getByRole('button', { name: '保存', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: '已保存' })).toBeVisible()
  await expect(page.locator('.editor-footer')).toContainText('修订 2')
  await page.locator('button[data-type="edit-mode"]').click()
  await page.locator('button[data-mode="sv"]').click()
  await expect(page.locator('textarea.vditor-sv')).toHaveValue(/已确认的会议内容。/)
  await page.locator('button[data-type="edit-mode"]').click()
  await page.locator('button[data-mode="ir"]').click()
  await expect(editor(page)).toContainText('已确认的会议内容。')

  await newNote(page, '下周议题')
  await expect(meetings).toContainText('会议（2）')
  await putText(page, '暂缓发布。')
  const first = page.getByRole('button', { name: '打开笔记 会议记录' })
  await first.click()
  await page.getByRole('dialog').getByRole('button', { name: '继续编辑' }).click()
  await expect(editor(page)).toContainText('暂缓发布。')
  await first.click()
  await page.getByRole('dialog').getByRole('button', { name: '保存并继续' }).click()
  await expect(editor(page)).toContainText('已确认的会议内容。')

  await putText(page, '临时草稿不保存。')
  await page.getByRole('button', { name: '打开笔记 下周议题' }).click()
  await page.getByRole('dialog').getByRole('button', { name: '放弃修改' }).click()
  await expect(editor(page)).toContainText('暂缓发布。')
  await first.click()
  await expect(editor(page)).not.toContainText('临时草稿不保存。')
  await expect(editor(page)).toContainText('已确认的会议内容。')

  await noteAction(page, '重命名笔记')
  await page.getByRole('dialog').getByLabel('笔记标题').fill('例会纪要')
  await page.getByRole('dialog').getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('heading', { name: '例会纪要', exact: true })).toBeVisible()
  await noteAction(page, '移动笔记')
  await page.getByRole('dialog').getByLabel('目标笔记本').selectOption({ label: '已归档' })
  await page.getByRole('dialog').getByRole('button', { name: '确定' }).click()
  await expect(page.locator('.editor-location')).toHaveText('已归档')
  await expect(meetings).toContainText('会议（1）')
  await expect(archive).toContainText('已归档（1）')
  await noteAction(page, '复制笔记')
  await expect(page.getByRole('heading', { name: '例会纪要 (副本)', exact: true })).toBeVisible()
  await expect(editor(page)).toContainText('已确认的会议内容。')
  await expect(archive).toContainText('已归档（2）')
  await noteAction(page, '删除笔记')
  await page.getByRole('dialog').getByRole('button', { name: '确认删除' }).click()
  await expect(page.getByRole('button', { name: '打开笔记 例会纪要 (副本)' })).toHaveCount(0)
  await expect(archive).toContainText('已归档（1）')

  await page.getByRole('button', { name: '会议 的笔记本操作' }).click()
  await page.getByRole('dialog').getByRole('button', { name: '移动笔记本' }).click()
  await page.getByRole('dialog').getByLabel('目标上级目录').selectOption({ label: '已归档' })
  await page.getByRole('dialog').getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('button', { name: '打开笔记 下周议题' })).toBeVisible()

  await page.getByRole('button', { name: '项目资料 的笔记本操作' }).click()
  await page.getByRole('dialog').getByRole('button', { name: '重命名笔记本' }).click()
  await page.getByRole('dialog').getByLabel('笔记本名称').fill('项目')
  await page.getByRole('dialog').getByRole('button', { name: '确定' }).click()
  await expect(page.getByRole('heading', { name: '项目', exact: true })).toBeVisible()
  await page.getByRole('button', { name: '项目 的笔记本操作', exact: true }).click()
  await page.getByRole('dialog').getByRole('button', { name: '删除笔记本' }).click()
  await page.getByRole('dialog').getByRole('button', { name: '确认删除' }).click()
  await expect(page.getByRole('button', { name: '项目 的笔记本操作', exact: true })).toHaveCount(0)

  await page.setViewportSize({ width: 390, height: 800 })
  await page.getByRole('button', { name: '‹ 笔记本' }).click()
  await page.getByRole('button', { name: '已归档', exact: true }).click()
  await page.getByRole('button', { name: '打开笔记 例会纪要', exact: true }).click()
  await expect(editor(page)).toContainText('已确认的会议内容。')
  await expect(page.getByRole('complementary', { name: '笔记本' })).toBeHidden()
  await page.getByRole('button', { name: '‹ 笔记', exact: true }).click()
  await expect(page.getByRole('region', { name: '笔记列表' })).toBeVisible()
})

test('keeps the local draft when another session saves a newer revision', async ({ page, browser }) => {
  await page.goto('/')
  await login(page)
  await newBook(page, '双端编辑')
  await newNote(page, '冲突验证')
  const noteUrl = page.url()
  expect(new URL(noteUrl).searchParams.get('note')).toBeTruthy()

  const other = await browser.newPage()
  try {
    await other.goto(new URL('/login', noteUrl).href)
    await login(other)
    await other.goto(noteUrl)
    await putText(other, '另一端已保存。')
    await other.keyboard.press('Control+s')
    await expect(other.locator('.editor-footer')).toContainText('修订 2')
  } finally {
    await other.close()
  }

  await putText(page, '当前浏览器的草稿。')
  await page.getByRole('button', { name: '保存', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: '编辑冲突' })).toBeVisible()
  await expect(editor(page)).toContainText('当前浏览器的草稿。')

  await page.getByRole('button', { name: '重新载入' }).click()
  await page.getByRole('dialog').getByRole('button', { name: '放弃修改' }).click()
  await expect(editor(page)).toContainText('另一端已保存。')
  await page.reload()
  await expect(page.getByRole('heading', { name: '冲突验证' })).toBeVisible()
  await expect(editor(page)).toContainText('另一端已保存。')
})
