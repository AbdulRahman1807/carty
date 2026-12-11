import { expect, test, type Page, type Request } from '@playwright/test';
import { buyNow, fillShipping, open, reviewOrder, shipping } from './checkout';
import { MOCK_ORDER, mockGatewayOrder } from './checkoutMocks';
import { stubRazorpayCheckout } from './razorpayStub';

// A customer who has paid but whose bank hasn't confirmed it yet has been charged: the receipt
// says the payment is being confirmed, never offers to pay again, and turns to paid by itself.
// Paying from the receipt tells the customer what the server said, as checkout does.

const payAgain = (page: Page) => page.getByRole('button', { name: 'Complete Payment Now' });

test('a payment the bank is still confirming is waited for on the receipt, and never offered again', async ({ page }) => {
  await stubRazorpayCheckout(page, 'pay');
  // The server's payment check is held back and answered "still processing"; it is sent later.
  let heldCheck: Request | undefined;
  await page.route('**/api/v1/payments/verify', (route) => {
    heldCheck = route.request();
    return route.fulfill({ status: 202, json: { success: true, data: { processing: true, requires_review: false } } });
  });

  await buyNow(page);
  await fillShipping(page, shipping());
  await reviewOrder(page);
  await page.getByRole('button', { name: 'Place Order' }).click();

  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  await expect(page.getByText('Payment received. We are confirming it with the bank.', { exact: false })).toBeVisible();
  await expect(page.getByRole('heading', { name: 'Confirming Your Payment' })).toBeVisible();
  await expect(page.getByText("Please don't pay again.", { exact: false })).toBeVisible();
  await expect(payAgain(page)).toHaveCount(0);

  // The bank confirms it: the receipt reads the order again by itself and shows it paid.
  await page.unroute('**/api/v1/payments/verify');
  expect((await page.request.fetch(heldCheck!)).ok()).toBe(true);
  await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible({ timeout: 15_000 });
});

test.describe('paying from the receipt', () => {
  const unpaid = { ...MOCK_ORDER, status: 'pending', payment_status: 'unpaid', subtotal: '500.0', discount: '0.0', tax: '0.0', shipping_fee: '50.0', total: '550.0', created_at: new Date().toISOString(), expires_at: new Date(Date.now() + 30 * 60_000).toISOString(), order_items: [] };

  async function receipt(page: Page, verify: { status?: number; json: object }) {
    const shown = { order: { ...unpaid } as Record<string, unknown> };
    await page.route(`**/api/v1/orders/${MOCK_ORDER.order_number}`, (route) => route.fulfill({ json: { success: true, data: shown.order } }));
    await mockGatewayOrder(page);
    await page.route('**/api/v1/payments/verify', (route) => route.fulfill({ status: verify.status ?? 200, json: verify.json }));
    await stubRazorpayCheckout(page, 'pay');
    await open(page, `/order-confirmation/${MOCK_ORDER.order_number}`);
    await expect(page.getByRole('heading', { name: 'Awaiting Payment' })).toBeVisible();
    return shown;
  }

  test('a payment the server sends to review is not called verified', async ({ page }) => {
    await receipt(page, { json: { success: true, data: { requires_review: true } } });
    await payAgain(page).click();
    await expect(page.getByText('Payment requires review. Please check your order status.')).toBeVisible();
    await expect(page.getByText(/verified/i)).toHaveCount(0);
  });

  test('a payment the bank is still confirming is waited for, not offered again', async ({ page }) => {
    const shown = await receipt(page, { status: 202, json: { success: true, data: { processing: true } } });
    await payAgain(page).click();
    await expect(page.getByText('Payment received. We are confirming it with the bank.', { exact: false })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Confirming Your Payment' })).toBeVisible();
    await expect(payAgain(page)).toHaveCount(0);

    shown.order = { ...unpaid, status: 'confirmed', payment_status: 'paid' };
    await expect(page.getByRole('heading', { name: 'Thank You! Order Confirmed' })).toBeVisible({ timeout: 15_000 });
  });

  test('an order the server says is being confirmed, on any device, offers no payment', async ({ page }) => {
    await page.route(`**/api/v1/orders/${MOCK_ORDER.order_number}`, (route) =>
      route.fulfill({ json: { success: true, data: { ...unpaid, payment_awaiting_capture: true } } }));
    await open(page, `/order-confirmation/${MOCK_ORDER.order_number}`);
    await expect(page.getByRole('heading', { name: 'Confirming Your Payment' })).toBeVisible();
    await expect(payAgain(page)).toHaveCount(0);
  });
});
