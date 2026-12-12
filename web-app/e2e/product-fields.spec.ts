import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// The store's own product fields: the team makes them on their own page, gives them to a category,
// orders them there, renames and deletes them. Everything made here is deleted again.

test('a field is made, given to a category, ordered there, renamed and deleted', async ({ page }) => {
  await signIn(page, OWNER);
  // The seeded category the products are in (lib/tasks/e2e.rake).
  const category = 'E2E Clothing';

  const stamp = Date.now().toString().slice(-6);
  const size = `Size ${stamp}`;
  const length = `Length ${stamp}`;
  const fields = page.getByRole('list', { name: 'Product fields' });
  const dialog = page.getByRole('dialog');
  const addField = async (name: string, fill: () => Promise<void>) => {
    await page.getByRole('button', { name: 'Add field' }).click();
    await dialog.getByLabel('Name').fill(name);
    await fill();
    await dialog.getByRole('button', { name: 'Save field' }).click();
    await expect(dialog).toHaveCount(0);
    await expect(fields.getByText(name, { exact: true })).toBeVisible();
  };

  await open(page, '/admin/product-fields');
  await addField(size, async () => {
    await dialog.getByLabel('Kind').selectOption('pick_list');
    await dialog.getByLabel('Choices, one per line').fill('Small\nLarge');
    await dialog.getByLabel('Let shoppers filter by it').check();
    await dialog.getByRole('checkbox', { name: category, exact: true }).check();
  });
  await addField(length, async () => {
    await dialog.getByLabel('Kind').selectOption('number');
    await dialog.getByLabel('Unit (optional)').fill('mm');
    await dialog.getByRole('checkbox', { name: category, exact: true }).check();
  });
  await expect(fields.getByRole('listitem').filter({ hasText: size })).toContainText('Pick list · 1 category · 0 products · Shopper filter');
  await expect(fields.getByRole('listitem').filter({ hasText: length })).toContainText('Number (mm)');

  // In the category editor the two can be swapped, and the order is kept.
  const openCategory = async () => {
    await open(page, '/admin/category');
    await page.getByRole('row').filter({ hasText: category }).first().getByTitle('Edit category').click();
    return page.getByRole('list', { name: "This category's fields" }).getByRole('listitem').filter({ hasText: stamp });
  };
  let own = await openCategory();
  await expect(own).toHaveText([size, length]);
  await page.getByRole('button', { name: `Move ${length} up` }).click();
  await expect(own).toHaveText([length, size]);
  own = await openCategory();
  await expect(own).toHaveText([length, size]);

  await open(page, '/admin/product-fields');
  await page.getByRole('button', { name: `Edit ${size}` }).click();
  await dialog.getByLabel('Name').fill(`Fit ${stamp}`);
  await dialog.getByRole('button', { name: 'Save field' }).click();
  await expect(fields.getByText(`Fit ${stamp}`, { exact: true })).toBeVisible();

  for (const name of [`Fit ${stamp}`, length]) {
    await page.getByRole('button', { name: `Delete ${name}` }).click();
    await page.getByRole('button', { name: 'Delete', exact: true }).click();
    await expect(fields.getByText(name, { exact: true })).toHaveCount(0);
  }
});
