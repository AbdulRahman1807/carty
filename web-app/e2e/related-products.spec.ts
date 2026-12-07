import { expect, test, type Page } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';
import { PRODUCT_NAME, PRODUCT_PATH } from './constants';

const JACKET_NAME = 'E2E Jacket';
const JACKET_PATH = '/products/e2e-jacket';

// A titled row under the product page, found by its heading.
const shelf = (page: Page, title: string) => page.locator('section').filter({ has: page.getByRole('heading', { name: title }) });
const heading = (page: Page, name: string) => page.getByRole('heading', { level: 2, name });

test('a product page offers other products from its category, never the product itself', async ({ page }) => {
  await open(page, PRODUCT_PATH);
  await expect(heading(page, PRODUCT_NAME)).toBeVisible();

  const related = shelf(page, 'You may also like');
  await expect(related.getByText(JACKET_NAME)).toBeVisible();
  await expect(related.getByText(PRODUCT_NAME)).toBeHidden();

  // The shopper can carry on from there.
  await related.getByText(JACKET_NAME).click();
  await expect(page).toHaveURL(new RegExp(`${JACKET_PATH}$`));
  await expect(heading(page, JACKET_NAME)).toBeVisible();
});

test('the products a shopper looked at before show under the one they are on, and survive a reload', async ({ page }) => {
  await open(page, PRODUCT_PATH);
  await expect(heading(page, PRODUCT_NAME)).toBeVisible();
  // Nothing viewed before: no row.
  await expect(page.getByRole('heading', { name: 'Recently viewed' })).toBeHidden();

  await open(page, JACKET_PATH);
  const viewed = shelf(page, 'Recently viewed');
  await expect(viewed.getByText(PRODUCT_NAME)).toBeVisible();
  await expect(viewed.getByText(JACKET_NAME)).toBeHidden();

  // A reload keeps the history; the tee's own page now lists the jacket.
  await open(page, PRODUCT_PATH);
  await expect(shelf(page, 'Recently viewed').getByText(JACKET_NAME)).toBeVisible();
});

test('signing in and reloading keep the history, and signing out forgets it', async ({ page }) => {
  await signIn(page);
  await openSignedIn(page, PRODUCT_PATH);
  await expect(heading(page, PRODUCT_NAME)).toBeVisible();
  await openSignedIn(page, JACKET_PATH);
  await expect(shelf(page, 'Recently viewed').getByText(PRODUCT_NAME)).toBeVisible();

  await page.reload();
  await expect(page.locator('html[data-hydrated]')).toBeAttached();
  await expect(shelf(page, 'Recently viewed').getByText(PRODUCT_NAME)).toBeVisible();

  await page.locator('nav button', { hasText: 'E2E' }).click();
  await page.getByRole('button', { name: 'Sign Out' }).click();
  await expect(page.getByRole('link', { name: 'Login' })).toBeVisible();
  expect(await page.evaluate(() => localStorage.getItem('recently_viewed'))).toBeNull();
});
