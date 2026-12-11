// "Remove unavailable items" on a guest cart (hooks/useCartActions): guest lines are numbered by
// position, so removing one renumbers the lines after it. The lines are removed last first, so
// each number still points at the line it was taken from.
import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { guestCart } from '../src/services/guestCart.ts';
import { unavailableLineIds } from '../src/lib/cart.ts';

const STORE = 'store-alpha';

function memoryStorage() {
  let store = {};
  return {
    getItem: (key) => store[key] ?? null,
    setItem: (key, value) => { store[key] = String(value); },
    removeItem: (key) => { delete store[key]; },
    clear: () => { store = {}; },
  };
}

function cartOf(lines) {
  lines.forEach(([name], index) => guestCart.addItem({ productId: index + 1, productVariantId: index + 101, quantity: 1, productName: name, price: 100 }, STORE));
  const unavailable = new Set(lines.filter(([, available]) => !available).map(([name]) => name));
  // The cart page marks lines unavailable from the server's summary.
  return guestCart.getCart(STORE).items.map((item) => ({ ...item, is_available: !unavailable.has(item.product_name) }));
}

// What the hook does: remove each id it was given, one after another.
const removeUnavailable = (items) => {
  for (const id of unavailableLineIds(items)) guestCart.removeItem(id, STORE);
  return guestCart.getCart(STORE).items.map((item) => item.product_name);
};

describe('removing the unavailable lines of a guest cart', () => {
  beforeEach(() => {
    globalThis.window = { localStorage: memoryStorage(), location: { hostname: 'store-alpha.cartyshop.store', search: '' } };
  });

  it('keeps the line the shopper wants when the unavailable ones come first', () => {
    assert.deepEqual(removeUnavailable(cartOf([['Shirt', false], ['Cap', false], ['Shoes', true]])), ['Shoes']);
  });

  it('removes every unavailable line when they come after an available one', () => {
    assert.deepEqual(removeUnavailable(cartOf([['Shoes', true], ['Cap', false], ['Belt', false]])), ['Shoes']);
  });

  it('leaves a cart with nothing unavailable as it is', () => {
    assert.deepEqual(removeUnavailable(cartOf([['Shoes', true], ['Cap', true]])), ['Shoes', 'Cap']);
  });
});
