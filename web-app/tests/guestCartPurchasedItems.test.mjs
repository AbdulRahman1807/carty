// web-app/tests/guestCartPurchasedItems.test.mjs
// The cart survives until an order is paid; then only what that order bought is removed.
import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { guestCart } from '../src/services/guestCart.ts';

function createLocalStorageMock() {
  let store = {};
  return {
    getItem: (key) => (key in store ? store[key] : null),
    setItem: (key, value) => { store[key] = String(value); },
    removeItem: (key) => { delete store[key]; },
    clear: () => { store = {}; },
  };
}

const SLUG = 'shop-alpha';
const add = (variant, quantity, price = 100) =>
  guestCart.addItem({ productId: variant * 10, productVariantId: variant, quantity, price, productName: `P${variant}` }, SLUG);
const lines = () => guestCart.getCart(SLUG).items.map((i) => [i.product_variant_id, i.quantity]);

describe('Guest cart: removing a paid order\'s items', () => {
  beforeEach(() => {
    globalThis.window = { localStorage: createLocalStorageMock(), location: { hostname: 'localhost', search: '' } };
  });

  it('removes only the purchased quantities and keeps everything else', () => {
    add(1, 3);
    add(2, 1);
    add(3, 2); // added after checkout started: not part of the order
    guestCart.removePurchased('ORD-1', [{ product_variant_id: 1, quantity: 2 }, { product_variant_id: 2, quantity: 1 }], SLUG);
    assert.deepEqual(lines(), [[1, 1], [3, 2]]);
  });

  it('runs at most once per order number, so re-opening an old receipt is harmless', () => {
    add(1, 1);
    guestCart.removePurchased('ORD-1', [{ product_variant_id: 1, quantity: 1 }], SLUG);
    assert.deepEqual(lines(), []);

    add(1, 1); // the customer buys the same product again later
    guestCart.removePurchased('ORD-1', [{ product_variant_id: 1, quantity: 1 }], SLUG);
    assert.deepEqual(lines(), [[1, 1]], 'the new line must survive viewing the old receipt');
  });

  it('ignores items without a variant and never goes below zero', () => {
    add(1, 1);
    guestCart.removePurchased('ORD-2', [{ product_variant_id: null, quantity: 5 }, { product_variant_id: 1, quantity: 9 }], SLUG);
    assert.deepEqual(lines(), []);
  });

  it('does nothing without a store (fails closed like the rest of the guest cart)', () => {
    const res = guestCart.removePurchased('ORD-3', [{ product_variant_id: 1, quantity: 1 }], null);
    assert.deepEqual(res.items, []);
  });
});
