// Customers request returns from their account; the store team approves, declines and receives
// them from the order. Calls go to the existing return endpoints.
import { describe, it, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { apiService } = await import('../src/api/apiService.ts');
const { ReturnsAPI, RETURN_REASONS, RETURN_STATUS_LABELS } = await import('../src/api/returns.ts');

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');
const { profileSource } = await import('./support/profileSources.mjs');
const { orderDetailsSource } = await import('./support/orderDetailsSources.mjs');

describe('RETURNS-01 — return API calls', () => {
  const original = { post: apiService.post, patch: apiService.patch };
  afterEach(() => Object.assign(apiService, original));

  const capture = (method) => {
    const calls = [];
    apiService[method] = async (url, data) => { calls.push({ url, data }); return { success: true, data: {} }; };
    return calls;
  };

  it('a customer request posts the reason, note and items to the order', async () => {
    const calls = capture('post');
    await ReturnsAPI.request(42, { reason: 'Doesn’t fit', notes: 'Too small', items: [{ order_item_id: 7, quantity: 1 }] });
    assert.deepEqual(calls, [{ url: '/orders/42/return_request', data: { reason: 'Doesn’t fit', notes: 'Too small', items: [{ order_item_id: 7, quantity: 1 }] } }]);
  });

  it('the store team approves, declines with a reason, and receives with restock and refund', async () => {
    const calls = capture('patch');
    await ReturnsAPI.approve(5, 'ok');
    await ReturnsAPI.reject(5, 'Worn');
    await ReturnsAPI.receive(5, { restock: false, refund_amount: 100, notes: undefined });
    assert.deepEqual(calls.map((c) => c.url), ['/order_returns/5/approve', '/order_returns/5/reject', '/order_returns/5/receive']);
    assert.deepEqual(calls[1].data, { reason: 'Worn' });
    assert.deepEqual(calls[2].data, { restock: false, refund_amount: 100, notes: undefined });
  });

  it('every return status has a customer-facing label, and the reasons are a short fixed list', () => {
    for (const status of ['requested', 'approved', 'rejected', 'completed']) {
      assert.ok(RETURN_STATUS_LABELS[status], status);
    }
    assert.ok(RETURN_REASONS.length >= 4 && RETURN_REASONS.includes('Other'));
  });
});

describe('RETURNS-02 — where returns appear', () => {
  it('the account offers "Request return" only on eligible orders and lists the customer\'s returns', () => {
    const profile = profileSource();
    assert.match(profile, /order\.return_options\?\.eligible && \(/);
    assert.match(profile, /Request return/);
    assert.match(profile, /<OrderReturnSummary returns=\{order\.order_returns \|\| \[\]\} \/>/);
  });

  it('the return form needs at least one item and a reason, and caps the note', () => {
    const modal = read('src/components/orders/ReturnRequestModal.tsx');
    assert.match(modal, /selected\.length > 0 && reason !== ''/);
    assert.match(modal, /maxLength=\{NOTE_LIMIT\}/);
    assert.match(modal, /const NOTE_LIMIT = 1000;/);
  });

  it('the admin order view handles returns, and its status buttons leave returns alone', () => {
    const details = orderDetailsSource();
    assert.match(details, /<OrderReturnsPanel returns=\{order\?\.order_returns \?\? \[\]\}/);
    // The buttons offer only the server's next statuses (Order#team_next_statuses), which never include returns.
    assert.match(details, /order\?\.next_statuses/);
    const panel = read('src/components/orders/OrderReturnsPanel.tsx');
    assert.match(panel, /!isOwner && toPaise\(refund\) > toPaise\(ret\.refund_amount\)/, 'staff cannot refund more than the items\' value');
    assert.match(panel, /step\.kind === 'reject' && note\.trim\(\) === ''/, 'declining needs a reason for the customer');
  });

  it('the refund policy describes the real process: the account button, a return address, no courier pickup', () => {
    const policy = read('src/pages/legal/RefundPolicy.tsx');
    assert.match(policy, /Request return/);
    assert.match(policy, /return address in our email/);
    assert.doesNotMatch(policy, /reverse logistics|Courier Pickup|24–48 hours/);
  });
});
