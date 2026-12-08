import type { Page } from '@playwright/test';

// Stand-ins for what the store-settings page is told, and recorders for what it sends. A real save
// would change the seeded store for every spec that runs after it, so the specs that save answer
// the save themselves; the one that really saves puts the store back.
// Nothing here changes the page; it only decides what the API says back.

const api = (path: string) => `**/api/v1${path}`;

type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- the API's own JSON, patched field by field

/** A complete store the specs can reason about: every field has a value, and it is not the default. */
export const STORE = {
  store_name: 'Acme Stores',
  tagline: 'Quality goods',
  description: 'We sell things',
  contact: { email: 'help@acme.test', phone: '+91 98765 43210', address: '12 MG Road, Mumbai' },
  legal: {
    legal_entity_name: 'Acme Retail LLP',
    entity_structure: 'limited_liability_partnership',
    registration_number: 'AAA-1234',
    gstin: '27ABCDE1234F1Z5',
    gst_exempt: false,
    registered_address: '1 Registered Road, Mumbai',
    customer_support_email: 'care@acme.test',
    customer_support_phone: '+91 22 1234 5678',
    grievance_officer: {
      name: 'Rajesh Kumar',
      designation: 'Grievance Officer',
      email: 'grievance@acme.test',
      phone: '+91 22 8765 4321',
      address: '2 Officer Lane, Mumbai',
    },
  },
};

export const BUSINESS = {
  shipping_flat_rate: 60,
  free_shipping_threshold: 1000,
  remote_surcharge: 120,
  tax_rate: 0.18,
  prices_include_tax: true,
  gst_state: 'Maharashtra',
  shipping_tax_method: 'proportional',
  invoice_prefix: 'ACM',
  credit_note_prefix: 'CRN',
  return_window_days: 10,
  standard_delivery_days: '2-4 days',
  remote_delivery_days: '',
  cod_enabled: 'true',
  cod_max_order_value: '4000',
  review_requests_enabled: 'false',
  order_notification_emails: ['a@acme.test', 'b@acme.test'],
  unserviceable_pincodes: ['560001', '7440'],
};

export const TAX_REGISTRATION = {
  status: 'configured',
  seller_state: 'Maharashtra',
  gstin_state: 'Maharashtra',
  source: 'gst_state',
  fiscal_year: '2026-27',
  locked_prefixes: [],
};

/**
 * What the settings page loads: the real answer with the store above laid over it, then `change`
 * (called with the answer's data). The save is answered with the same data, and every save body
 * is recorded in the returned list.
 */
export async function mockSettings(page: Page, change: (data: Json) => void = () => {}) {
  const saves: Json[] = [];
  let loaded: Json = {};
  await page.route(api('/admin/storefront/config'), async (route) => {
    if (route.request().method() === 'PATCH') {
      saves.push(route.request().postDataJSON() as Json);
      return route.fulfill({ json: { success: true, data: loaded } });
    }
    if (route.request().method() !== 'GET') return route.fallback();
    const response = await route.fetch();
    const body = await response.json();
    // Copies, so a spec that changes the store in `change` doesn't change it for the specs after it.
    Object.assign(body.data.storefront_config, structuredClone(STORE));
    body.data.business_settings = structuredClone(BUSINESS);
    body.data.tax_registration = structuredClone(TAX_REGISTRATION);
    change(body.data);
    loaded = body.data;
    return route.fulfill({ response, json: body });
  });
  return saves;
}

/** Publishing and returning to draft are answered, not done: the store must stay published for the specs that follow. */
export async function mockStatusChange(page: Page, action: 'publish' | 'unpublish', message: string) {
  const posts: Json[] = [];
  await page.route(api(`/admin/storefront/${action}`), (route) => {
    posts.push({});
    return route.fulfill({ json: { success: true, message } });
  });
  return posts;
}

/** The signed-in account, with its email not verified. */
export async function unverifiedOwner(page: Page) {
  await page.route(api('/me'), async (route) => {
    const response = await route.fetch();
    const body = await response.json();
    body.data.email_verified = false;
    body.data.email_verified_at = null;
    await route.fulfill({ response, json: body });
  });
}
