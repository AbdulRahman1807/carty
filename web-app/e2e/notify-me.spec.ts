import { expect, test } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';

// The seeded cap is sold out in its only size. A signed-in customer asks to be emailed when it's
// back, it survives a reload, and they can change their mind.
const CAP_PATH = '/products/e2e-cap';
const ask = (page: import('@playwright/test').Page) => page.getByRole('button', { name: "Email me when it's back" });

test('a customer follows a sold-out size, and stops following it', async ({ page }) => {
  await open(page, CAP_PATH);
  await expect(page.getByText('Out of Stock')).toBeVisible();
  // Not signed in: a way to sign in, not a button.
  await expect(page.getByRole('link', { name: 'Sign in', exact: true })).toBeVisible();
  await expect(ask(page)).toBeHidden();

  await signIn(page);
  await openSignedIn(page, CAP_PATH);
  await ask(page).click();
  await expect(page.getByText("We'll email you once when it's back.").first()).toBeVisible();

  await openSignedIn(page, CAP_PATH);
  await expect(page.getByRole('button', { name: "Don't email me" })).toBeVisible();
  await page.getByRole('button', { name: "Don't email me" }).click();
  await expect(ask(page)).toBeVisible();
});
