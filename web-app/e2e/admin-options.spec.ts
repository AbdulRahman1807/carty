import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// The store team names a product's options in the admin form, and shoppers get the rows for them.
test('the owner sets colour and size on a new product and the product page offers them', async ({ page }) => {
  await signIn(page, OWNER);
  await open(page, '/admin/products');
  await page.getByRole('button', { name: 'Add Product' }).click();

  await page.getByPlaceholder('Product name...').fill('E2E Scarf');
  await page.locator('select').filter({ hasText: 'Select category' }).selectOption({ label: 'E2E Clothing' });
  await page.getByRole('button', { name: /^Variants/ }).click();

  await page.getByLabel('First option name').fill('Colour');
  await page.getByLabel('Second option name').fill('Size');
  await page.getByRole('button', { name: 'Add variant' }).click();
  const names = page.getByPlaceholder('e.g. Large');
  await names.nth(0).fill('Red');
  await page.getByPlaceholder('0.00').nth(0).fill('300');
  await page.getByPlaceholder('SKU-001').nth(0).fill('E2E-SCARF-1');
  await names.nth(1).fill('Red / L');
  await page.getByPlaceholder('0.00').nth(1).fill('300');
  await page.getByPlaceholder('SKU-001').nth(1).fill('E2E-SCARF-2');

  // A variant that isn't a colour and a size is refused, with what to do about it.
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Name it like <Colour> / <Size>')).toBeVisible();

  await names.nth(0).fill('Red / S');
  await expect(page.getByText('Colour: Red · Size: S, L')).toBeVisible();
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Product created')).toBeVisible();

  await open(page, '/products/e2e-scarf');
  await expect(page.getByRole('group', { name: 'Colour' }).getByRole('button', { name: 'Red' })).toBeVisible();
  await expect(page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'L', exact: true })).toBeVisible();
});
