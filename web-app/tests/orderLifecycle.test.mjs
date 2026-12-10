// The admin order screen follows the order lifecycle: it offers only the statuses the server
// says can come next, asks for tracking details when shipping, and confirms a cancellation.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');
const { orderDetailsSource } = await import('./support/orderDetailsSources.mjs');

describe('LIFECYCLE-01 — order status buttons', () => {
  const details = orderDetailsSource();

  it('offers only the next statuses from the server, not a fixed list', () => {
    assert.match(details, /const nextStatuses = \(order\?\.next_statuses \?\? \[\]\)\.filter/);
    assert.doesNotMatch(details, /value: "pending"|LOCKED_STATUSES/);
  });

  it('shipping sends the carrier and tracking number, and needs both', () => {
    assert.match(details, /status: "shipped",\s+carrier_name: shipping\.carrier_name\.trim\(\),\s+tracking_number: shipping\.tracking_number\.trim\(\)/);
    assert.match(details, /disabled=\{!shipping\.carrier_name\.trim\(\) \|\| !shipping\.tracking_number\.trim\(\)\}/);
  });

  it('cancelling asks first and says what happens to stock and money', () => {
    assert.match(details, /<ConfirmDialog\s+isOpen=\{cancelling\}/);
    assert.match(details, /customer is refunded in full/);
  });

  it('after a change the screen shows the server\'s copy of the order', () => {
    const page = read('src/pages/admin/AdminOrders.tsx');
    assert.match(page, /const updated = await updateMutation\.mutateAsync\(\{ id: selectedOrder\.id, payload: change \}\);/);
    assert.match(page, /if \(updated\) setSelectedOrder\(updated\);/);
  });
});
