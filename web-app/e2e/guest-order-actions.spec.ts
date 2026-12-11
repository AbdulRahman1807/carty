import { expect, test } from '@playwright/test';
import { buyNow, fillShipping, open, reviewOrder, shipping } from './checkout';
import { deliverOrder } from './orders';
import { stubRazorpayCheckout } from './razorpayStub';

// What a guest can do from their receipt with the order's guest token, as a signed-in customer
// can from their account: cancel until it ships (a paid order is refunded), and return once delivered.

async function guestOrder(page: import('@playwright/test').Page, pay: 'online' | 'on delivery') {
  if (pay === 'online') await stubRazorpayCheckout(page, 'pay');
  await buyNow(page);
  await fillShipping(page, shipping());
  await reviewOrder(page);
  if (pay === 'on delivery') await page.getByRole('radio', { name: /Cash on delivery/ }).check();
  await page.getByRole('button', { name: 'Place Order' }).click();
  await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible();
  return new URL(page.url()).pathname.split('/').pop()!;
}

test('a guest cancels their paid order from the receipt, and is told it will be refunded', async ({ page }) => {
  await guestOrder(page, 'online');

  await page.getByRole('button', { name: 'Cancel Order' }).click();
  await expect(page.getByText('you paid will be refunded to your original payment method', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Keep Order' }).locator('xpath=..').getByRole('button', { name: 'Cancel Order' }).click();

  await expect(page.getByText('Order cancelled successfully')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Cancel Order' })).toHaveCount(0);
});

test('a guest requests a return from the receipt once the order is delivered', async ({ page, request }) => {
  const orderNumber = await guestOrder(page, 'on delivery');
  await deliverOrder(request, orderNumber);
  await open(page, `/order-confirmation/${orderNumber}`);

  await page.getByRole('button', { name: 'Request return' }).click();
  await expect(page.getByText(`Return items from order #${orderNumber}`)).toBeVisible();
  await page.getByRole('checkbox').first().check();
  await page.getByLabel('Reason').selectOption('Damaged or defective');
  await page.getByRole('button', { name: 'Request return' }).last().click();

  await expect(page.getByText('Return requested. We’ll email you once the store has reviewed it.')).toBeVisible();
});
