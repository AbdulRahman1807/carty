import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// Until the team writes them, the store has no About or FAQ page. Writing them publishes and links them.
test('the About and FAQ pages appear once the owner writes them', async ({ page, browser, baseURL, request }) => {
  // The store as it starts: no pages written (an earlier run of this test writes them).
  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  expect(login.ok()).toBe(true);
  const cleared = await request.put('/api/v1/admin/store_pages', {
    headers: { Authorization: `Bearer ${(await login.json()).data.token}` },
    data: { about: '', faq: [] },
  });
  expect(cleared.ok()).toBe(true);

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

// React (in development) loads the pages twice when the editor opens. Whichever load answers late,
// it must not wipe what the owner has typed in the meantime.
for (const held of [1, 2]) {
  test(`text typed while the pages are still loading is what gets saved (load ${held} answers late)`, async ({ browser, baseURL }) => {
    const context = await browser.newContext({ baseURL });
    const admin = await context.newPage();
    await signIn(admin, OWNER);
    let loads = 0;
    let heldLoadAnswered = false;
    await admin.route('**/api/v1/admin/store_pages', async (route) => {
      if (route.request().method() !== 'GET') return route.fallback();
      loads += 1;
      if (loads !== held) return route.fulfill({ json: { success: true, data: { about: '', faq: [] } } });
      await new Promise((resolve) => setTimeout(resolve, 1500));
      await route.fulfill({ json: { success: true, data: { about: '', faq: [] } } });
      heldLoadAnswered = true;
    });
    let saved: unknown;
    await admin.route('**/api/v1/admin/store_pages', async (route) => {
      if (route.request().method() !== 'PUT') return route.fallback();
      saved = route.request().postDataJSON();
      return route.fulfill({ json: { success: true, data: saved } });
    });

    await open(admin, '/admin/online-store?tab=pages');
    await admin.getByLabel('About us text').fill('We make plain cotton tees in Surat.');
    await expect.poll(() => heldLoadAnswered).toBe(true);
    await admin.getByRole('button', { name: 'Save pages' }).click();
    await expect(admin.getByText('Pages saved').first()).toBeVisible();
    expect(saved).toEqual({ about: 'We make plain cotton tees in Surat.', faq: [] });
    await admin.unrouteAll({ behavior: 'wait' });
    await context.close();
  });
}
