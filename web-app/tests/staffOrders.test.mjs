// The store team creates an order for a customer; the server prices it and emails the customer
// a link to pay. The form never sets prices, status or payment.
import { describe, it, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { apiService } = await import('../src/api/apiService.ts');
const { StaffOrderAPI, addressSnapshot } = await import('../src/api/staffOrders.ts');

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

describe('STAFF-ORDERS-01 — API calls', () => {
  const original = { post: apiService.post, get: apiService.get };
  afterEach(() => Object.assign(apiService, original));

  it('creates the order on the admin endpoint with the customer, address, items and the total shown', async () => {
    const calls = [];
    apiService.post = async (url, data) => { calls.push({ url, data }); return { success: true, data: {} }; };
    const payload = { customer_id: 3, address_id: 9, items: [{ product_id: 1, product_variant_id: 2, quantity: 1 }], expected_total: '149.99' };
    await StaffOrderAPI.create(payload);
    assert.deepEqual(calls, [{ url: '/admin/orders', data: payload }]);
  });

  it('reads the customer\'s saved addresses', async () => {
    const calls = [];
    apiService.get = async (url) => { calls.push(url); return { success: true, data: [] }; };
    await StaffOrderAPI.customerAddresses(3);
    assert.deepEqual(calls, ['/admin/customers/3/addresses']);
  });

  it('turns a saved address into the order\'s address format for pricing', () => {
    const snap = addressSnapshot({
      id: 1, full_name: 'Asha', phone_number: '9876500000', address_line_1: '1 MG Road', address_line_2: 'Flat 2',
      city: 'Pune', state: 'Maharashtra', postal_code: '411001', country: 'IN',
    });
    assert.deepEqual(snap, { full_name: 'Asha', phone: '9876500000', address: '1 MG Road, Flat 2', city: 'Pune', state: 'Maharashtra', zip_code: '411001', country: 'IN' });
  });
});

describe('STAFF-ORDERS-02 — the form', () => {
  const form = read('src/components/orders/AddOrderModal.tsx');

  it('has no fields for status, payment, shipping fee, tax or prices', () => {
    const payload = form.slice(form.indexOf('const handleCreate'), form.indexOf('const footer'));
    assert.match(payload, /customer_id: customer\.id/);
    assert.doesNotMatch(payload, /status|shipping_fee|tax|price/);
    assert.doesNotMatch(form, /payment_status|1\.18/);
  });

  it('shows the server\'s price and sends the total it showed', () => {
    assert.match(form, /useStaffOrderQuote\(customer, items, deliveryAddress, setPaymentMethod\)/);
    assert.match(read('src/hooks/useStaffOrderQuote.ts'), /orderService\.previewOrder\(\{ items: quoteItems, shipping_address: address \}\)/);
    assert.match(form, /expected_total: String\(quote\.total\)/);
  });

  // The create button stays disabled until there is a customer, an address, items and a price:
  // e2e/staff-orders.spec.ts.

  it('creating an order goes to the admin endpoint, not checkout', () => {
    const hook = read('src/hooks/useOrder.ts');
    assert.match(hook, /StaffOrderAPI\.create\(payload\)/);
    assert.doesNotMatch(read('src/api/order.ts'), /create\(payload/);
  });
});
