import type { Page } from '@playwright/test';
import { stubRazorpayCheckout } from './razorpayStub';

// Stand-ins for the API answers a real run can't produce on demand (an unserviceable PIN, a payment
// that needs review, a gateway that fails to start), and recorders for what the page sent.
// Nothing here changes the page; it only decides what the API says back.

const api = (path: string) => `**/api/v1${path}`;
const pathOf = (url: string) => new URL(url).pathname.replace(/^\/api\/v1/, '');

type Json = Record<string, unknown>;

/** The JSON body of every request of this method to this API path, in the order they were sent. */
export function recordRequests(page: Page, method: string, path: string) {
  const bodies: Json[] = [];
  page.on('request', (request) => {
    if (request.method() === method && pathOf(request.url()) === path) bodies.push(request.postDataJSON() as Json);
  });
  return bodies;
}

/** The real quote from the API, changed by `change` (called with the quote and the request's number, from 1). */
export async function changeQuote(page: Page, change: (quote: Json, call: number) => void) {
  let call = 0;
  await page.route(api('/orders/preview'), async (route) => {
    const response = await route.fetch();
    const body = await response.json();
    change(body.data, ++call);
    await route.fulfill({ response, json: body });
  });
}

/** A quote that does not depend on the database, for addresses and carts the API doesn't know. */
export const QUOTE = {
  subtotal: '500.00',
  discount: '0.00',
  shipping_fee: '50.00',
  tax: '0.00',
  tax_inclusive: true,
  total: '550.00',
  serviceable: true,
  items: [{ product_name: 'E2E Tee', variant_name: 'Default', quantity: 1, total: '500.00' }],
  estimated_delivery_label: 'Delivery in 3 to 5 days',
  cash_on_delivery: { available: true, reason: null },
};

export async function mockQuote(page: Page, quote: Json = QUOTE) {
  await page.route(api('/orders/preview'), (route) => route.fulfill({ json: { success: true, data: quote } }));
}

/** A failed API call: the server's `error` sentence, as the API sends it. */
export async function failRequest(page: Page, path: string, status: number, error: string, method?: string) {
  await page.route(api(path), (route) =>
    !method || route.request().method() === method
      ? route.fulfill({ status, json: { success: false, error } })
      : route.fallback(),
  );
}

export const MOCK_ORDER = { id: 9001, order_number: 'ORD-MOCK-1', guest_token: 'guest-token-1', payment_method: 'online' };

/** POST /orders answers with a placed order instead of creating one. */
export async function mockPlacedOrder(page: Page, order: Json = {}) {
  await page.route(api('/orders'), (route) =>
    route.request().method() === 'POST'
      ? route.fulfill({ json: { success: true, data: { ...MOCK_ORDER, ...order } } })
      : route.fallback(),
  );
}

export async function mockGatewayOrder(page: Page) {
  await page.route(api('/payments/create_order'), (route) =>
    route.fulfill({
      json: {
        success: true,
        data: {
          razorpay_order_id: 'order_MOCK1',
          amount: 55000,
          currency: 'INR',
          key_id: 'rzp_test_e2e',
          order_id: MOCK_ORDER.id,
          order_number: MOCK_ORDER.order_number,
          is_reused: false,
        },
      },
    }),
  );
}

/** What POST /payments/verify says: the fields of VerifyPaymentResponse. */
export async function mockVerify(page: Page, result: Json) {
  await page.route(api('/payments/verify'), (route) =>
    route.fulfill({ json: { success: true, data: { order_id: MOCK_ORDER.id, order_number: MOCK_ORDER.order_number, status: 'confirmed', payment_status: 'paid', requires_review: false, ...result } } }),
  );
}

/** The whole online-payment path with the gateway "paying": the order, the gateway order and the checkout window. */
export async function mockOnlinePayment(page: Page, verify: Json = {}, window: 'pay' | 'dismiss' = 'pay') {
  await mockPlacedOrder(page);
  await mockGatewayOrder(page);
  await mockVerify(page, verify);
  await stubRazorpayCheckout(page, window);
}

/** Every navigation the app makes, with the state it hands to the next page. Read with navigations(). */
export async function recordNavigations(page: Page) {
  await page.addInitScript(() => {
    const w = window as unknown as { __navigations: { url: string; state: unknown }[] };
    w.__navigations = [];
    const push = history.pushState.bind(history);
    history.pushState = (state, unused, url) => {
      w.__navigations.push({ url: String(url), state });
      push(state, unused, url);
    };
  });
}

export const navigations = (page: Page) =>
  page.evaluate(() => (window as unknown as { __navigations: { url: string; state: { usr?: Json } }[] }).__navigations);

/** The state the app handed to the order confirmation page. */
export async function confirmationState(page: Page) {
  const last = (await navigations(page)).findLast((entry) => entry.url.includes('/order-confirmation/'));
  return { url: last?.url, state: last?.state?.usr };
}

/** The saved addresses a signed-in customer has, as GET /addresses returns them. */
export async function mockSavedAddresses(page: Page, addresses: Json[]) {
  await page.route(api('/addresses?*'), (route) =>
    route.request().method() === 'GET' ? route.fulfill({ json: { success: true, data: addresses } }) : route.fallback(),
  );
}

const ADDRESS = { address_type: 'shipping', country: 'IN', address_line_2: null };
export const HOME = {
  ...ADDRESS, id: 11, full_name: 'Asha Home', phone_number: '9876543210', address_line_1: '12 MG Road', address_line_2: 'Flat 4',
  city: 'Mumbai', state: 'Maharashtra', postal_code: '400001', is_default: true,
};
export const OFFICE = {
  ...ADDRESS, id: 12, full_name: 'Asha Office', phone_number: '9123456780', address_line_1: '7 Brigade Road',
  city: 'Bengaluru', state: 'Karnataka', postal_code: '560001', is_default: false,
};
export const ABROAD = {
  ...ADDRESS, id: 13, country: 'US', full_name: 'Asha Abroad', phone_number: '2025550123', address_line_1: '1 Main St',
  city: 'Austin', state: 'Texas', postal_code: '73301', is_default: false,
};
