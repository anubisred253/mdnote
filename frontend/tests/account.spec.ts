import { expect, test, type Page } from '@playwright/test'

const username = process.env.MDNOTE_E2E_USER!
const oldPassword = process.env.MDNOTE_E2E_PASSWORD!
const newPassword = 'workspace-password-updated'

async function login(page: Page, password: string) {
  await page.getByLabel('账户名').fill(username)
  await page.getByLabel('密码', { exact: true }).fill(password)
  await page.getByRole('button', { name: '登录', exact: true }).click()
}

test('changes the login password in settings and invalidates other sessions', async ({ page, browser }) => {
  await page.goto('/')
  await login(page, oldPassword)
  await expect(page.getByRole('button', { name: '设置', exact: true })).toBeVisible()

  const other = await browser.newPage()
  try {
    await other.goto(page.url())
    await login(other, oldPassword)
    await expect(other.getByRole('button', { name: '退出登录' })).toBeVisible()

    await page.getByRole('button', { name: '设置', exact: true }).click()
    await page.getByRole('dialog').getByRole('button', { name: '修改登录密码' }).click()
    const dialog = page.getByRole('dialog', { name: '修改登录密码' })
    const submit = dialog.getByRole('button', { name: '保存新密码' })

    await dialog.getByLabel('当前登录密码', { exact: true }).fill('wrong account password')
    await dialog.getByLabel('新登录密码', { exact: true }).fill(newPassword)
    await dialog.getByLabel('确认新登录密码', { exact: true }).fill(newPassword + '!')
    await expect(submit).toBeDisabled()

    await dialog.getByLabel('确认新登录密码', { exact: true }).fill(newPassword)
    await submit.click()
    await expect(dialog.getByRole('alert')).toHaveText('当前登录密码有误。')

    await dialog.getByLabel('当前登录密码', { exact: true }).fill(oldPassword)
    await dialog.getByLabel('新登录密码', { exact: true }).fill(newPassword)
    await dialog.getByLabel('确认新登录密码', { exact: true }).fill(newPassword)
    await submit.click()
    await expect(page.getByText('登录密码已更新。')).toBeVisible()
    expect((await page.request.get('/api/notebooks')).status()).toBe(200)
    expect((await other.request.get('/api/notebooks')).status()).toBe(401)

    await page.getByRole('button', { name: '退出登录' }).click()
    await expect(page.getByRole('heading', { name: '登录笔记库' })).toBeVisible()
    await login(page, oldPassword)
    await expect(page.getByRole('alert')).toContainText('账户名或密码有误')
    await login(page, newPassword)
    await expect(page.getByRole('button', { name: '退出登录' })).toBeVisible()
  } finally {
    await other.close()
  }
})
