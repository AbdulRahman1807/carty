import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { CUSTOMER, OWNER, PRODUCT_NAME } from './constants';

// The store team creates an order for a customer from the admin orders list. The create button
// stays disabled until the order has a customer, a delivery address, an item and the server's price.
test('the staff create-order button waits for a customer, an address, an item and a price', async ({ page }) => {
  await signIn(page, OWNER);
  await open(page, '/admin/orders');
  await page.getByRole('button', { name: 'Create order' }).click();
  const dialog = page.getByRole('dialog', { name: 'Create an order for a customer' });
  const create = dialog.getByRole('button', { name: /^Create order and email link/ });
  await expect(create).toBeDisabled();

  await dialog.getByLabel('Search customers').fill(CUSTOMER.email);
  await dialog.getByRole('button', { name: new RegExp(CUSTOMER.email) }).click();
  // A typed address, whether or not this customer has saved ones.
  await dialog.getByRole('radio', { name: /Another address|Enter the delivery address/ }).check();
  await expect(create).toBeDisabled();

  await dialog.getByLabel('Search products').fill(PRODUCT_NAME);
  await dialog.getByRole('button', { name: new RegExp(PRODUCT_NAME) }).click();
  await expect(create).toBeDisabled(); // no address yet, so no price

  await dialog.getByLabel('Full name').fill('E2E Customer');
  await dialog.getByLabel('Mobile number').fill('9876543210');
  await dialog.getByLabel('Street address').fill('12 MG Road');
  await dialog.getByLabel('City').fill('Mumbai');
  await dialog.getByLabel('State').selectOption('Maharashtra');
  await dialog.getByLabel('PIN code').fill('400001');
  await expect(create).toBeEnabled();
  await expect(create).toContainText('₹');

  await dialog.getByRole('button', { name: `Remove ${PRODUCT_NAME}` }).click();
  await expect(create).toBeDisabled();
});
