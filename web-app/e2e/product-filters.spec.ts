import { expect, test } from '@playwright/test';
import { open } from './checkout';
import { PRODUCT_NAME } from './constants';

// The seeded tee has the brand Acme and the jacket Zed; the tee has reviews averaging 3.5 stars.
const card = (page: import('@playwright/test').Page, name: string) => page.getByRole('link', { name: new RegExp(name) }).first();

test('the Brand filter lists brands with their counts and narrows the listing', async ({ page }) => {
  await open(page, '/products');
  const brand = page.getByRole('group', { name: 'Brand' });
  await expect(brand.getByLabel(/Acme/)).toBeVisible();
  await expect(brand.getByLabel(/Zed/)).toBeVisible();

  await brand.getByLabel(/Acme/).click();
  await expect(page).toHaveURL(/brand=Acme/);
  await expect(card(page, PRODUCT_NAME)).toBeVisible();
  await expect(page.getByText('E2E Jacket')).toBeHidden();

  // The other brand is still offered, counted without the pick.
  await expect(brand.getByLabel(/Zed/)).toBeVisible();
  await brand.getByLabel(/Acme/).click();
  await expect(page.getByText('E2E Jacket').first()).toBeVisible();
});

test('"4 stars and up" leaves out products rated lower, and Top rated is a sort option', async ({ page }) => {
  await open(page, '/products');
  await expect(page.getByLabel('Sort:')).toContainText('Top rated');

  // The tee averages 3.5, so it is out; nothing else is rated.
  await page.getByLabel('4 stars and up').click();
  await expect(page).toHaveURL(/min_rating=4/);
  await expect(page.getByText('No products found')).toBeVisible();

  await page.getByLabel('4 stars and up').click();
  await expect(page).not.toHaveURL(/min_rating/);
  await page.getByLabel('Sort:').selectOption('rating');
  await expect(page).toHaveURL(/sort=rating/);
  // The rated tee comes before the unrated products.
  await expect(page.getByRole('link', { name: /E2E Tee/ }).first()).toBeVisible();
  const order = await page.locator('a[href^="/products/e2e-"]').evaluateAll((links) => [...new Set(links.map((link) => link.getAttribute('href')))]);
  expect(order[0]).toBe('/products/e2e-tee');
});

// F38: the results for what was typed first arrive while the shopper is still typing; the box
// keeps what they typed since, and that is searched too.
test('typing on while the previous search loads keeps every character', async ({ page }) => {
  await open(page, '/products');
  // The filter panel's box (the navbar's own search is a combobox).
  const box = page.getByRole('textbox', { name: 'Search products...' });

  // The results for "tee" are held until the shopper has typed on.
  let release!: () => void;
  const held = new Promise<void>((resolve) => { release = resolve; });
  const isTeeSearch = (url: URL) => url.searchParams.get('search') === 'tee';
  await page.route(isTeeSearch, async (route) => { await held; await route.fallback(); });

  const teeRequested = page.waitForRequest((request) => isTeeSearch(new URL(request.url())));
  await box.pressSequentially('tee');
  await teeRequested;
  await box.pressSequentially('s');
  release();

  await expect(page).toHaveURL(/search=tees/);
  await expect(box).toHaveValue('tees');
});
