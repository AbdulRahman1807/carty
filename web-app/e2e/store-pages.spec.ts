import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// Until the team writes them, the store has no About or FAQ page. Writing them publishes and links them.
test('the About and FAQ pages appear once the owner writes them', async ({ page, browser, baseURL }) => {
  const missing = await page.goto('/faq');
  expect(missing?.status()).toBe(404);
  await open(page, '/');
  await expect(page.getByRole('link', { name: 'About us' })).toBeHidden();

  const context = await browser.newContext({ baseURL });
  const admin = await context.newPage();
  await signIn(admin, OWNER);
  await open(admin, '/admin/online-store?tab=pages');
  await admin.getByLabel('About us text').fill('We make plain cotton tees in Surat.');
  await admin.getByRole('button', { name: 'Add a question' }).click();
  await admin.getByRole('textbox', { name: 'Question 1' }).fill('Do you ship abroad?');
  await admin.getByRole('textbox', { name: 'Answer' }).fill('Not yet, only within India.');
  await admin.getByRole('button', { name: 'Save pages' }).click();
  await expect(admin.getByText('Pages saved').first()).toBeVisible();
  await context.close();

  await open(page, '/about');
  await expect(page.getByText('We make plain cotton tees in Surat.')).toBeVisible();
  await open(page, '/faq');
  await page.getByText('Do you ship abroad?').click();
  await expect(page.getByText('Not yet, only within India.')).toBeVisible();
  await expect(page.getByRole('link', { name: 'About us' })).toBeVisible();
});
