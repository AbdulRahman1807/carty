import type { Page } from '@playwright/test';

// Stand-ins for what the account page is told, and recorders for what it sends. The account specs
// need orders in every state and addresses that change as they are used; the real store would have
// to be driven through checkout and the owner's screens for each. Answering the requests keeps the
// states exact and leaves the seeded store as found for the specs that follow.
// Nothing here changes the page; it only decides what the API says back.

const api = (path: string) => `**/api/v1${path}`;

type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- the API's own JSON

// Dates are fixed and far from today, so "expired" and "returns closed" mean the same on every run.
export const PAST = '2020-01-15T10:00:00.000Z';
export const FUTURE = '2099-01-15T10:00:00.000Z';

const ITEM = {
  id: 1,
  product_id: 1,
  product_name: 'Linen Shirt',
  variant_name: 'M / Blue',
  price: '900.00',
  quantity: 1,
  total: '900.00',
  product: { id: 1, name: 'Linen Shirt', images: [] },
};

/** An order as the customer's list shows it: delivered and paid, unless `overrides` says otherwise. */
export const order = (overrides: Json = {}): Json => ({
  id: 1,
  order_number: 'ORD-E2E-0001',
  status: 'delivered',
  payment_status: 'paid',
  payment_method: 'online',
  subtotal: '900.00',
  discount: '0.00',
  tax: '0.00',
  shipping_fee: '0.00',
  total: '900.00',
  amount_due_on_delivery: '0.00',
  created_at: '2020-03-04T10:00:00.000Z',
  user: { id: 1, name: 'E2E Customer', email_address: 'e2e.customer@example.com' },
  shipping_address: {
    full_name: 'E2E Customer',
    email: 'e2e.customer@example.com',
    phone: '9876543210',
    address: '12 MG Road',
    city: 'Mumbai',
    state: 'Maharashtra',
    zip_code: '400001',
  },
  order_items: [{ ...ITEM }],
  order_returns: [],
  return_options: { eligible: false, deadline: null, items: [] },
  ...overrides,
});

export const items = (count: number): Json[] =>
  Array.from({ length: count }, (_, i) => ({ ...ITEM, id: i + 1, product_name: `Item ${i + 1}` }));

/** The customer's order list. `loads` counts how often the page has asked for it. */
export async function mockOrders(page: Page, orders: Json[]) {
  const state = { orders, loads: 0 };
  await page.route(
    (url) => url.pathname === '/api/v1/orders',
    (route) => {
      if (route.request().method() !== 'GET') return route.fallback();
      state.loads += 1;
      return route.fulfill({
        json: { success: true, data: { data: state.orders, meta: { current_page: 1, per_page: 20, total_pages: 1, total_count: state.orders.length } } },
      });
    },
  );
  return state;
}

/** Cancelling an order: answered with `reply`, and recorded. A success also changes the order in the list. */
export async function mockCancel(page: Page, state: { orders: Json[] }, reply: Json = { success: true }) {
  const cancelled: number[] = [];
  await page.route(api('/orders/*/cancel'), (route) => {
    const id = Number(new URL(route.request().url()).pathname.split('/').slice(-2)[0]);
    cancelled.push(id);
    if (reply.success) state.orders = state.orders.map((o) => (o.id === id ? { ...o, status: 'cancelled' } : o));
    return route.fulfill({ json: reply });
  });
  return cancelled;
}

/** The customer's saved addresses, kept as the page changes them. */
export const address = (overrides: Json = {}): Json => ({
  id: 1,
  full_name: 'Asha Rao',
  phone_number: '9876543210',
  address_line_1: '12 MG Road',
  address_line_2: null,
  city: 'Mumbai',
  state: 'Maharashtra',
  postal_code: '400001',
  country: 'IN',
  is_default: false,
  address_type: 'shipping',
  ...overrides,
});

export async function mockAddresses(page: Page, initial: Json[]) {
  const state = { addresses: initial, loads: 0, creates: [] as Json[], updates: [] as { id: number; body: Json }[], defaults: [] as number[], deletes: [] as number[] };
  const idOf = (url: string, from = -1) => Number(new URL(url).pathname.split('/').slice(from)[0]);

  await page.route(
    (url) => url.pathname === '/api/v1/addresses',
    (route) => {
      const method = route.request().method();
      if (method === 'GET') {
        state.loads += 1;
        return route.fulfill({ json: { success: true, data: state.addresses } });
      }
      if (method === 'POST') {
        const body = route.request().postDataJSON().address as Json;
        state.creates.push(body);
        const created = address({ ...body, id: 100 + state.creates.length });
        state.addresses = [...state.addresses, created];
        return route.fulfill({ json: { success: true, data: created } });
      }
      return route.fallback();
    },
  );
  await page.route(api('/addresses/*/set_default'), (route) => {
    const id = idOf(route.request().url(), -2);
    state.defaults.push(id);
    state.addresses = state.addresses.map((a) => ({ ...a, is_default: a.id === id }));
    return route.fulfill({ json: { success: true } });
  });
  await page.route(
    (url) => /^\/api\/v1\/addresses\/\d+$/.test(url.pathname),
    (route) => {
      const id = idOf(route.request().url());
      const method = route.request().method();
      if (method === 'PATCH') {
        const body = route.request().postDataJSON().address as Json;
        state.updates.push({ id, body });
        state.addresses = state.addresses.map((a) => (a.id === id ? { ...a, ...body } : a));
        return route.fulfill({ json: { success: true } });
      }
      if (method === 'DELETE') {
        state.deletes.push(id);
        state.addresses = state.addresses.filter((a) => a.id !== id);
        return route.fulfill({ json: { success: true } });
      }
      return route.fallback();
    },
  );
  return state;
}
