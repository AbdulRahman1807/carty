import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// The store's own product fields: the team makes them on their own page, gives them to a category,
// orders them there, renames and deletes them, fills them in on a product and turns a
// specification into one. Everything made here is deleted again.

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

test('a specification becomes a field, both are filled in on a product, and survive a change of category', async ({ page, request }) => {
  const stamp = Date.now().toString().slice(-6);
  const height = `Height ${stamp}`;
  const warranty = `Warranty ${stamp}`;
  const origin = `Made in ${stamp}`;
  const name = `Field Probe ${stamp}`;

  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  const headers = { Authorization: `Bearer ${(await login.json()).data.token}` };
  const categories = (await (await request.get("/api/v1/categories?per_page=200", { headers })).json()).data.data as { id: number; name: string }[];
  const clothing = categories.find((each) => each.name === 'E2E Clothing')!;
  const other = (await (await request.post('/api/v1/categories', { headers, data: { category: { name: `Probe ${stamp}`, is_active: true } } })).json()).data;
  const made = await request.post('/api/v1/products', {
    headers,
    data: { product: { name, category_id: clothing.id, status: 'active',
      variants_attributes: [{ name: 'One size', sku: `PROBE-${stamp}`, price: 100, stock: 5 }],
      product_attributes_attributes: [{ key: warranty, value: '1 year' }] } },
  });
  expect(made.ok()).toBe(true);
  const product = (await made.json()).data as { id: number; slug: string };

  try {
    await signIn(page, OWNER);
    const dialog = page.getByRole('dialog');

    await open(page, '/admin/product-fields');
    await page.getByRole('button', { name: 'Add field' }).click();
    await dialog.getByLabel('Name').fill(height);
    await dialog.getByLabel('Kind').selectOption('number');
    await dialog.getByLabel('Unit (optional)').fill('cm');
    await dialog.getByRole('checkbox', { name: 'E2E Clothing', exact: true }).check();
    await dialog.getByRole('button', { name: 'Save field' }).click();
    await expect(dialog).toHaveCount(0);

    // The specification typed on the product becomes a field, after a look at what would happen.
    await page.getByRole('button', { name: `Make this a field: ${warranty}` }).click();
    await dialog.getByRole('checkbox', { name: 'E2E Clothing', exact: true }).check();
    await dialog.getByRole('button', { name: 'Preview' }).click();
    await expect(dialog.getByText(`1 value will become ${warranty}.`)).toBeVisible();
    await dialog.getByRole('button', { name: 'Make field' }).click();
    await expect(dialog).toHaveCount(0);
    await expect(page.getByRole('list', { name: 'Product fields' }).getByText(warranty, { exact: true })).toBeVisible();

    const openSpecs = async () => {
      await open(page, '/admin/products');
      await page.getByRole('row').filter({ hasText: name }).getByTitle('Edit product').click();
      await page.getByRole('button', { name: /^Specifications/ }).click();
    };
    await openSpecs();
    await expect(page.getByLabel(warranty)).toHaveValue('1 year');
    await page.getByLabel(`${height} (cm)`).fill('7 cm');
    await page.getByRole('button', { name: 'Save changes' }).click();
    await expect(page.getByText('Enter a number, without the unit')).toBeVisible();
    await page.getByLabel(`${height} (cm)`).fill('7');
    await page.getByRole('button', { name: 'Add specification' }).click();
    await page.getByLabel('Specification 1 name').fill(origin);
    await page.getByLabel('Specification 1 value').fill('UK');
    await page.getByRole('button', { name: 'Save changes' }).click();
    await expect(page.getByRole('button', { name: /^Specifications/ })).toHaveCount(0);

    // Field values first, in the order the category lists them, the number with its unit.
    const listed = page.getByRole('region', { name: 'Specifications' });
    await open(page, `/products/${product.slug}`);
    await expect(listed.locator('dt')).toHaveText([height, warranty, origin]);
    await expect(listed.locator('dd')).toHaveText(['7 cm', '1 year', 'UK']);

    // A category without these fields keeps their values, apart.
    await openSpecs();
    await page.getByRole('button', { name: 'Details' }).click();
    await page.locator('select').filter({ hasText: 'Select category' }).selectOption(String(other.id));
    await page.getByRole('button', { name: /^Specifications/ }).click();
    await expect(page.getByRole('list', { name: 'Not used by this category' }).getByRole('listitem')).toContainText([`${warranty}: 1 year`, `${height}: 7`]);
    await expect(page.getByLabel('Specification 1 value')).toHaveValue('UK');
    await page.getByRole('button', { name: 'Save changes' }).click();
    await expect(page.getByRole('button', { name: /^Specifications/ })).toHaveCount(0);

    await open(page, `/products/${product.slug}`);
    await expect(listed.locator('dt')).toHaveCount(3);
  } finally {
    await request.delete(`/api/v1/products/${product.id}`, { headers });
    const fields = (await (await request.get('/api/v1/admin/product_fields', { headers })).json()).data as { id: number; label: string }[];
    for (const field of fields.filter((each) => each.label.endsWith(stamp))) await request.delete(`/api/v1/admin/product_fields/${field.id}`, { headers });
    await request.delete(`/api/v1/categories/${other.id}`, { headers });
  }
});

test('the owner makes a filterable field, fills it on a product and a shopper filters by it', async ({ page, request }) => {
  const stamp = Date.now().toString().slice(-6);
  const finish = `Finish ${stamp}`;
  // A comma in a value: it is still one value.
  const picked = 'Mirror, polished';
  const name = `Filter Probe ${stamp}`;

  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  const headers = { Authorization: `Bearer ${(await login.json()).data.token}` };
  const categories = (await (await request.get('/api/v1/categories?per_page=200', { headers })).json()).data.data as { id: number; name: string }[];
  const clothing = categories.find((each) => each.name === 'E2E Clothing')!;
  const made = await request.post('/api/v1/products', {
    headers,
    data: { product: { name, category_id: clothing.id, status: 'active',
      variants_attributes: [{ name: 'One size', sku: `FILTER-${stamp}`, price: 100, stock: 5 }] } },
  });
  expect(made.ok()).toBe(true);
  const product = (await made.json()).data as { id: number };

  try {
    await signIn(page, OWNER);
    const dialog = page.getByRole('dialog');
    await open(page, '/admin/product-fields');
    await page.getByRole('button', { name: 'Add field' }).click();
    await dialog.getByLabel('Name').fill(finish);
    await dialog.getByLabel('Kind').selectOption('pick_list');
    await dialog.getByLabel('Choices, one per line').fill(`Satin\n${picked}`);
    await dialog.getByLabel('Let shoppers filter by it').check();
    await dialog.getByRole('checkbox', { name: 'E2E Clothing', exact: true }).check();
    await dialog.getByRole('button', { name: 'Save field' }).click();
    await expect(dialog).toHaveCount(0);

    await open(page, '/admin/products');
    await page.getByRole('row').filter({ hasText: name }).getByTitle('Edit product').click();
    await page.getByRole('button', { name: /^Specifications/ }).click();
    await page.getByLabel(finish).selectOption(picked);
    await page.getByRole('button', { name: 'Save changes' }).click();
    await expect(page.getByRole('button', { name: /^Specifications/ })).toHaveCount(0);

    await open(page, '/products');
    const filter = page.getByRole('group', { name: finish });
    // Only the value some product has is offered.
    await expect(filter.getByRole('checkbox')).toHaveCount(1);
    await filter.getByLabel(picked).click();
    await expect(filter.getByLabel(picked)).toBeChecked();
    await expect(page.getByRole('link', { name: new RegExp(name) }).first()).toBeVisible();
    await expect(page.getByText('E2E Jacket')).toBeHidden();
    await filter.getByLabel(picked).click();
    await expect(page.getByText('E2E Jacket').first()).toBeVisible();

    // A collection rule suggests the field and its choices, and still takes anything typed.
    await open(page, '/admin/collections');
    await page.getByRole('button', { name: 'New collection' }).click();
    await page.getByText('Every active product that matches your rules').click();
    const suggested = async (label: string) =>
      page.locator(`datalist[id="${await page.getByLabel(label).getAttribute('list')}"] option`).evaluateAll((options) => options.map((option) => (option as HTMLOptionElement).value));
    await expect.poll(() => suggested('Attribute name')).toContain(finish);
    await page.getByLabel('Attribute name').fill(finish.toLowerCase());
    await expect.poll(() => suggested('Attribute value')).toEqual(['Satin', picked]);
  } finally {
    await request.delete(`/api/v1/products/${product.id}`, { headers });
    const fields = (await (await request.get('/api/v1/admin/product_fields', { headers })).json()).data as { id: number; label: string }[];
    for (const field of fields.filter((each) => each.label.endsWith(stamp))) await request.delete(`/api/v1/admin/product_fields/${field.id}`, { headers });
  }
});
