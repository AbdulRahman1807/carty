import { expect, type APIRequestContext, type Browser, type Page } from '@playwright/test';
import { OWNER } from './constants';
import { buyNow, fillShipping, open, openSignedIn, reviewOrder, shipping, signIn } from './checkout';
import { stubRazorpayCheckout } from './razorpayStub';
import type { Account } from './customers';

// Signs in as the customer, buys the seeded tee and returns the order number from the
// confirmation page. The customer pays on delivery, or online through the stand-in Razorpay
// (the order is then confirmed and paid, ready for a refund).
export async function placeOrder(page: Page, customer: Account, { pay = 'on delivery' }: { pay?: 'on delivery' | 'online' } = {}): Promise<string> {
  if (pay === 'online') await stubRazorpayCheckout(page, 'pay');
  await signIn(page, customer);
  const addresses = page.waitForResponse(
    (response) => response.url().includes('/api/v1/addresses') && response.request().method() === 'GET'
  );
  await buyNow(page, { signedIn: true });
  // A customer's first order saves the address; from then on checkout offers it, already chosen,
  // once the saved addresses have loaded.
  const saved = (await (await addresses).json()).data;
  if (saved.length > 0) {
    await expect(page.getByText('Saved delivery addresses')).toBeVisible();
  } else {
    await fillShipping(page, shipping({ fullName: customer.name, email: customer.email }));
  }
  await reviewOrder(page);
  if (pay === 'on delivery') await page.getByRole('radio', { name: /Cash on delivery/ }).check();
  await page.getByRole('button', { name: 'Place Order' }).click();
  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  if (pay === 'online') await expect(page.getByText('Your payment was successfully received and verified.', { exact: false })).toBeVisible();
  return new URL(page.url()).pathname.split('/').pop()!;
}

// The store team's side of fulfilment, through the API: the owner marks the order as being
// prepared, shipped and delivered.
export async function deliverOrder(request: APIRequestContext, orderNumber: string) {
  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  expect(login.ok()).toBe(true);
  const headers = { Authorization: `Bearer ${(await login.json()).data.token}` };

  // Status changes take the order's id, the confirmation page shows its number.
  const found = await request.get(`/api/v1/orders/${orderNumber}`, { headers });
  expect(found.ok()).toBe(true);
  const id = (await found.json()).data.id;

  // The same request the admin's order page sends for each status.
  const steps: Record<string, string>[] = [
    { status: 'processing' },
    { status: 'shipped', carrier_name: 'E2E Couriers', tracking_number: 'E2E123456' },
    { status: 'delivered' },
  ];
  for (const order of steps) {
    const response = await request.patch(`/api/v1/orders/${id}`, { headers, data: { order } });
    expect(response.ok(), `${order.status}: ${(await response.text()).slice(0, 300)}`).toBe(true);
  }
}

// The owner, in a browser of their own, with the order's details open in the admin orders list.
export async function openOrderAsOwner(browser: Browser, baseURL: string | undefined, orderNumber: string) {
  const context = await browser.newContext({ baseURL });
  const admin = await context.newPage();
  await signIn(admin, OWNER);
  await open(admin, '/admin/orders');
  await admin.getByRole('row').filter({ hasText: orderNumber }).getByTitle('View details').click();
  await expect(admin.getByText(`Order Details: ${orderNumber}`)).toBeVisible();
  return { admin, context };
}

// The customer's page lists every order they have placed; this is one order's card.
export const orderCard = (page: Page, orderNumber: string) =>
  page
    .locator('div')
    .filter({ has: page.getByText(`Order #${orderNumber}`) })
    .filter({ has: page.getByRole('link', { name: 'View order' }) })
    .last();

export async function requestReturn(page: Page, orderNumber: string) {
  await openSignedIn(page, '/profile?tab=orders');
  await orderCard(page, orderNumber).getByRole('button', { name: 'Request return' }).click();
  await expect(page.getByText(`Return items from order #${orderNumber}`)).toBeVisible();
  await page.getByRole('checkbox').first().check();
  await page.getByLabel('Reason').selectOption('Damaged or defective');
  await page.getByLabel(/Details/).fill('The seam came apart.');
  await page.getByRole('button', { name: 'Request return' }).last().click();
  await expect(orderCard(page, orderNumber).getByText('RETURN REQUESTED').first()).toBeVisible();
}
