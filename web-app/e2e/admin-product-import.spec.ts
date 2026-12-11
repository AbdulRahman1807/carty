import { expect, test, type APIRequestContext, type Page } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// Admin › Products › Import. A saved variant keeps its stock unless the owner ticks "Update stock
// from file": an exported file holds the stock at export time, and writing it back would undo the
// sales made since.

const HEADERS = ['Handle', 'Title', 'Category', 'Status', 'GST rate (%)', 'HSN code', 'Variant name', 'Variant SKU', 'Variant price', 'Variant stock'];

const csv = (handle: string, sku: string, stock: number) =>
  `${HEADERS.join(',')}\n${[handle, 'Import Probe', 'E2E Clothing', 'active', '5', '6109', 'Medium', sku, '450', String(stock)].join(',')}\n`;

async function importFile(page: Page, text: string, updateStock: boolean) {
  await page.getByRole('button', { name: 'Import', exact: true }).first().click();
  const dialog = page.getByRole('dialog');
  await dialog.locator('input[type=file]').setInputFiles({ name: 'products.csv', mimeType: 'text/csv', buffer: Buffer.from(text) });
  const box = dialog.getByRole('checkbox', { name: /Update stock from file/ });
  if (updateStock) await box.check();
  await expect(box).toBeChecked({ checked: updateStock });
  await dialog.getByRole('button', { name: 'Check file' }).click();
  await expect(dialog.getByText('The file is ready to import')).toBeVisible();
  return dialog;
}

async function stockOf(request: APIRequestContext, handle: string) {
  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  const headers = { Authorization: `Bearer ${(await login.json()).data.token}` };
  const product = await request.get(`/api/v1/products/${handle}`, { headers });
  expect(product.ok()).toBe(true);
  return (await product.json()).data.variants[0].stock as number;
}

test('re-importing leaves a saved variant\'s stock alone unless "Update stock from file" is ticked', async ({ page, request }) => {
  const handle = `import-probe-${Date.now()}`;
  const sku = `IMP-${Date.now()}`;
  await signIn(page, OWNER);
  await open(page, '/admin/products');

  // A new variant takes the file's stock, ticked or not.
  let dialog = await importFile(page, csv(handle, sku, 5), false);
  await expect(dialog.getByText('1 new product')).toBeVisible();
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog).toBeHidden();
  expect(await stockOf(request, handle)).toBe(5);

  // Unticked: the check says the file's different stock won't be used, and the import keeps 5.
  dialog = await importFile(page, csv(handle, sku, 9), false);
  await expect(dialog.getByText('Stock not changed for 1 variant whose stock in the file differs')).toBeVisible();
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog).toBeHidden();
  expect(await stockOf(request, handle)).toBe(5);

  // Ticked: the check counts it as an update, and the import writes 9.
  dialog = await importFile(page, csv(handle, sku, 9), true);
  await expect(dialog.getByText('1 variant updated')).toBeVisible();
  await expect(dialog.getByText(/Stock not changed/)).toHaveCount(0);
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog).toBeHidden();
  expect(await stockOf(request, handle)).toBe(9);
});

test('changing the checkbox after a check asks for the file to be checked again', async ({ page }) => {
  await signIn(page, OWNER);
  await open(page, '/admin/products');
  const dialog = await importFile(page, csv(`import-probe-${Date.now()}`, `IMP-R-${Date.now()}`, 3), false);

  await dialog.getByRole('checkbox', { name: /Update stock from file/ }).check();

  await expect(dialog.getByText('The file is ready to import')).toBeHidden();
  await expect(dialog.getByRole('button', { name: 'Check file' })).toBeVisible();
});
