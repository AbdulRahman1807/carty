import { expect, test } from '@playwright/test';
import { open } from './checkout';
import { PRODUCT_NAME, PRODUCT_PATH } from './constants';

// The navbar's search box suggests products as the shopper types.
const searchBox = (page: import('@playwright/test').Page) => page.getByRole('combobox', { name: 'Search products...' });
const tee = (page: import('@playwright/test').Page) => page.getByRole('option', { name: new RegExp(PRODUCT_NAME) });

test('typing suggests matching products and picking one opens it', async ({ page }) => {
  await open(page, '/');
  await searchBox(page).fill('e2e t');

  await expect(tee(page)).toBeVisible();
  await expect(tee(page)).toContainText('₹500');
  await tee(page).click();

  await expect(page).toHaveURL(new RegExp(`${PRODUCT_PATH}$`));
  await expect(page.getByRole('heading', { level: 2, name: PRODUCT_NAME })).toBeVisible();
  await expect(searchBox(page)).toHaveValue('');
});

test('the arrow keys choose a suggestion and Enter opens it', async ({ page }) => {
  await open(page, '/');
  await searchBox(page).fill('e2e tee');
  await expect(tee(page)).toBeVisible();

  await searchBox(page).press('ArrowDown');
  await expect(tee(page)).toHaveAttribute('aria-selected', 'true');
  await searchBox(page).press('Enter');

  await expect(page).toHaveURL(new RegExp(`${PRODUCT_PATH}$`));
});

test('Enter with nothing chosen searches for what was typed', async ({ page }) => {
  await open(page, '/');
  await searchBox(page).fill('e2e tee');
  await expect(tee(page)).toBeVisible();

  await searchBox(page).press('Enter');

  await expect(page).toHaveURL(/\/products\?search=e2e%20tee$/);
});

test('one letter suggests nothing, and Escape closes the list', async ({ page }) => {
  await open(page, '/');
  await searchBox(page).fill('e');
  await expect(page.getByRole('listbox')).toBeHidden();

  await searchBox(page).fill('e2e');
  await expect(tee(page)).toBeVisible();
  await searchBox(page).press('Escape');
  await expect(page.getByRole('listbox')).toBeHidden();
});
