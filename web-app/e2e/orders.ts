import { expect, type APIRequestContext, type Browser, type Page } from '@playwright/test';
import { OWNER } from './constants';
import { buyNow, fillShipping, open, reviewOrder, shipping, signIn } from './checkout';

// Signs in as the seeded customer, buys the seeded tee with cash on delivery and returns the
// order number from the confirmation page.
export async function placeOrder(page: Page): Promise<string> {
  await signIn(page);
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
    await fillShipping(page, shipping({ fullName: 'E2E Customer', email: 'e2e.customer@example.com' }));
  }
  await reviewOrder(page);
  await page.getByRole('radio', { name: /Cash on delivery/ }).check();
  await page.getByRole('button', { name: 'Place Order' }).click();
  await expect(page).toHaveURL(/\/order-confirmation\/ORD-/);
  return new URL(page.url()).pathname.split('/').pop()!;
}

// The store team's side of fulfilment, through the API: the owner marks the order as being
// prepared, shipped and delivered.
export async function deliverOrder(request: APIRequestContext, orderNumber: string) {
  const login = await request.post('/api/v1/login', { data: { identifier: OWNER.email, password: OWNER.password } });
  expect(login.ok()).toBe(true);
  const headers = { Authorization: `Bearer ${(await login.json()).token}` };

  // The fulfilment endpoints take the order's id, the confirmation page shows its number.
  const found = await request.get(`/api/v1/orders/${orderNumber}`, { headers });
  expect(found.ok()).toBe(true);
  const id = (await found.json()).data.id;

  const steps: [string, Record<string, string>?][] = [
    ['processing'],
    ['ship', { carrier_name: 'E2E Couriers', tracking_number: 'E2E123456' }],
    ['deliver'],
  ];
  for (const [step, data] of steps) {
    const response = await request.patch(`/api/v1/orders/${id}/${step}`, { headers, data });
    expect(response.ok(), `${step}: ${(await response.text()).slice(0, 300)}`).toBe(true);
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
