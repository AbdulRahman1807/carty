import { expect, test } from '@playwright/test';
import { buyNow, fillShipping, reviewOrder, shipping } from './checkout';
import { stubRazorpayCheckout } from './razorpayStub';

test('a guest pays online and the order is confirmed', async ({ page }) => {
  await stubRazorpayCheckout(page, 'pay');
  await buyNow(page);
  await fillShipping(page, shipping());
  await reviewOrder(page);

  await expect(page.getByRole('radio', { name: /Pay online/ })).toBeChecked();
  await page.getByRole('button', { name: 'Place Order' }).click();

  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible();
  await expect(page.getByText('Your payment was successfully received and verified.', { exact: false })).toBeVisible();
  // A paid order gets its GST invoice straight away.
  await expect(page.getByRole('button', { name: 'Download tax invoice' })).toBeVisible();
});

test('closing the payment window leaves the order to pay later', async ({ page }) => {
  await stubRazorpayCheckout(page, 'dismiss');
  await buyNow(page);
  await fillShipping(page, shipping());
  await reviewOrder(page);

  await page.getByRole('button', { name: 'Place Order' }).click();

  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  await expect(page.getByRole('heading', { name: 'Order Placed — Payment Pending' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Complete Payment Now' })).toBeVisible();
});
