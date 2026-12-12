import { expect, test, type Page } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// The Add Product form's variant rows. A box the owner has to fill in starts empty, with a hint
// in grey, so they can start typing at once; a stock left empty means none in stock.

const openAddProduct = async (page: Page) => {
  await signIn(page, OWNER);
  await open(page, '/admin/products');
  await page.getByRole('button', { name: 'Add Product' }).click();
};
const openVariants = async (page: Page) => {
  await openAddProduct(page);
  await page.getByRole('button', { name: /^Variants/ }).click();
};
const numberBoxes = (page: Page) => ({
  price: page.getByPlaceholder('0.00', { exact: true }),
  mrp: page.getByPlaceholder('Printed MRP'),
  stock: page.getByPlaceholder('0', { exact: true }),
});

test.describe('the variant rows of a new product', () => {
  test('start with empty price, MRP and stock boxes, in the first row and in every row added', async ({ page }) => {
    await openVariants(page);
    const boxes = numberBoxes(page);
    for (const box of [boxes.price, boxes.mrp, boxes.stock]) await expect(box).toHaveValue('');

    await page.getByRole('button', { name: 'Add option' }).click();
    await page.getByLabel('First option name').fill('Size');
    for (const value of ['S', 'M']) {
      await page.getByLabel('Add a value to Size').fill(value);
      await page.getByLabel('Add a value to Size').press('Enter');
    }
    for (const box of [boxes.price, boxes.mrp, boxes.stock]) {
      await expect(box).toHaveCount(2);
      await expect(box.nth(1)).toHaveValue('');
    }
  });

  test('can be typed into straight away, and a stock left empty is saved as 0', async ({ page }) => {
    const posts: string[] = [];
    await page.route('**/api/v1/products', async (route) => {
      if (route.request().method() !== 'POST') return route.fallback();
      posts.push(route.request().postData() ?? '');
      return route.fulfill({ json: { success: true, data: { id: 99999, name: 'Probe', slug: 'probe', status: 'active', variants: [], images: [] } } });
    });
    await openAddProduct(page);
    await page.getByPlaceholder('Product name...').fill('Stock Probe');
    await page.locator('select').filter({ hasText: 'Select category' }).selectOption({ label: 'E2E Clothing' });
    await page.getByRole('button', { name: /^Variants/ }).click();

    const boxes = numberBoxes(page);
    await boxes.price.pressSequentially('450');
    await page.getByPlaceholder('SKU-001').fill('STOCK-PROBE-1');
    await expect(boxes.price).toHaveValue('450');

    await page.getByRole('button', { name: 'Save changes' }).click();

    await expect.poll(() => posts.length).toBe(1);
    expect(posts[0]).toMatch(/variants_attributes\]\[0\]\[stock\]"\r\n\r\n0\r\n/);
    expect(posts[0]).toMatch(/variants_attributes\]\[0\]\[price\]"\r\n\r\n450\r\n/);
  });
});
