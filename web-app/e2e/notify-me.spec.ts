import { expect, test } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';

// The seeded cap is sold out in its only size. A signed-in customer asks to be emailed when it's
// back, it survives a reload, and they can change their mind.
const CAP_PATH = '/products/e2e-cap';
const ask = (page: import('@playwright/test').Page) => page.getByRole('button', { name: "Email me when it's back" });

test('a customer follows a sold-out size, and stops following it', async ({ page }) => {
  await open(page, CAP_PATH);
  await expect(page.getByRole('button', { name: 'Add to Cart' })).toBeDisabled();
  // Not signed in: a way to sign in, not a button.
  await expect(page.getByText('to get an email when this is back in stock.')).toBeVisible();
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

// Sizes of an option product are picked as colour and size; a sold-out pair can be picked and followed.
test('a sold-out colour and size can be followed too, and the size is told apart from the others', async ({ page }) => {
  await signIn(page);
  await openSignedIn(page, '/products/e2e-jacket');
  await page.getByRole('group', { name: 'Colour' }).getByRole('button', { name: 'Navy', exact: true }).click();
  await page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'L', exact: true }).click();
  await ask(page).click();
  await expect(page.getByText("We'll email you once when it's back.").first()).toBeVisible();

  // Following Navy / L says nothing about Navy / M, which is in stock.
  await page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'M', exact: true }).click();
  await expect(ask(page)).toBeHidden();

  // Leave nothing following for the next run.
  await page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'L', exact: true }).click();
  await page.getByRole('button', { name: "Don't email me" }).click();
  await expect(ask(page)).toBeVisible();
});
