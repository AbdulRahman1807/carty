import { expect, test } from '@playwright/test';
import { COUPON } from './constants';
import { amountRow, buyNow, fillShipping, reviewOrder, shipping, signIn } from './checkout';
import { newCustomer } from './customers';

test('a guest orders with cash on delivery', async ({ page }) => {
  await buyNow(page);
  await fillShipping(page, shipping());
  await reviewOrder(page);
  await expect(page.getByText('Mumbai, Maharashtra 400001')).toBeVisible();

  await page.getByRole('radio', { name: /Cash on delivery/ }).check();
  await page.getByRole('button', { name: 'Place Order' }).click();

  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible();
  await expect(amountRow(page, 'To pay on delivery')).toContainText('₹550.00');
});

test('checkout will not go on without a phone number', async ({ page }) => {
  await buyNow(page);
  await fillShipping(page, shipping({ phone: '' }));
  await page.getByRole('button', { name: 'Review Order' }).click();

  // The browser's own required-field check stops the form.
  const phone = page.getByLabel('Phone Number');
  expect(await phone.evaluate((input: HTMLInputElement) => input.validity.valueMissing)).toBe(true);
  await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeHidden();
});

test('a signed-in customer uses a coupon and pays on delivery', async ({ page, request }) => {
  const customer = await newCustomer(request);
  await signIn(page, customer);
  await buyNow(page, { signedIn: true });
  await fillShipping(page, shipping({ fullName: customer.name, email: customer.email }));
  await reviewOrder(page);
  await expect(amountRow(page, 'Total')).toContainText('₹550.00');

  await page.getByLabel('Coupon code').fill(COUPON);
  await page.getByRole('button', { name: 'Apply' }).click();
  await expect(page.getByText(`Coupon ${COUPON} applied`)).toBeVisible();
  await expect(amountRow(page, 'Total')).toContainText('₹450.00');

  await page.getByRole('radio', { name: /Cash on delivery/ }).check();
  await page.getByRole('button', { name: 'Place Order' }).click();

  await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible();
  await expect(amountRow(page, 'To pay on delivery')).toContainText('₹450.00');
});
