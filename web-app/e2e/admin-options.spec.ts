import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// The store team names a product's options and types each value once; the variants are made
// from them, and shoppers get a row of choices for each option.
test('the owner types colour and size values once, and the product page offers the combinations', async ({ page }) => {
  await signIn(page, OWNER);
  await open(page, '/admin/products');
  await page.getByRole('button', { name: 'Add Product' }).click();

  await page.getByPlaceholder('Product name...').fill('E2E Scarf');
  await page.locator('select').filter({ hasText: 'Select category' }).selectOption({ label: 'E2E Clothing' });
  await page.getByRole('button', { name: /^Variants/ }).click();

  const addValue = async (option: string, value: string) => {
    const box = page.getByLabel(`Add a value to ${option}`);
    await box.fill(value);
    await box.press('Enter');
    await expect(page.getByLabel(`${option} value ${value}`)).toBeVisible();
  };
  await page.getByRole('button', { name: 'Add option' }).click();
  await page.getByLabel('First option name').fill('Colour');
  await addValue('Colour', 'Red');
  await addValue('Colour', 'Blu');
  await page.getByRole('button', { name: 'Add option' }).click();
  await page.getByLabel('Second option name').fill('Size');
  await addValue('Size', 'S');
  await addValue('Size', 'L');

  // Two colours and two sizes are four variants, none named by hand.
  const prices = page.getByPlaceholder('0.00');
  const skus = page.getByPlaceholder('SKU-001');
  await expect(prices).toHaveCount(4);
  await expect(page.getByPlaceholder('e.g. Large')).toHaveCount(0);

  // A value spelled wrong is corrected once, and every variant of it follows.
  await page.getByLabel('Colour value Blu').fill('Blue');
  await page.getByLabel('Colour value Blu').press('Enter');
  await expect(page.getByText('— Blue / L')).toBeVisible();

  // A combination that isn't sold is removed, and can be added back.
  await page.getByRole('button', { name: 'Remove variant' }).last().click();
  await expect(prices).toHaveCount(3);
  await expect(page.getByRole('button', { name: 'Sell Blue / L' })).toBeVisible();

  for (const [i, sku] of ['RED-S', 'RED-L', 'BLUE-S'].entries()) {
    await prices.nth(i).fill('300');
    await skus.nth(i).fill(`E2E-SCARF-${sku}`);
  }
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Product created')).toBeVisible();

  await open(page, '/products/e2e-scarf');
  await expect(page.getByRole('group', { name: 'Colour' }).getByRole('button', { name: 'Blue' })).toBeVisible();
  await expect(page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'L', exact: true })).toBeVisible();

  // Edited later, the saved variants keep their SKUs: a renamed value renames them, a new one adds its own.
  await open(page, '/admin/products');
  await page.getByRole('row').filter({ hasText: 'E2E Scarf' }).getByTitle('Edit product').click();
  await page.getByRole('button', { name: /^Variants/ }).click();
  await page.getByLabel('Colour value Red').fill('Maroon');
  await page.getByLabel('Colour value Red').press('Enter');
  await addValue('Size', 'M');
  await expect(skus).toHaveCount(5);
  await expect(skus.nth(0)).toHaveValue('E2E-SCARF-RED-S');
  await expect(page.getByText('— Maroon / S')).toBeVisible();
  for (const [i, sku] of ['MAROON-M', 'BLUE-M'].entries()) await skus.nth(3 + i).fill(`E2E-SCARF-${sku}`);
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Product updated')).toBeVisible();

  await open(page, '/products/e2e-scarf');
  await expect(page.getByRole('group', { name: 'Colour' }).getByRole('button', { name: 'Maroon' })).toBeVisible();
  await expect(page.getByRole('group', { name: 'Size' }).getByRole('button', { name: 'M', exact: true })).toBeVisible();
});
