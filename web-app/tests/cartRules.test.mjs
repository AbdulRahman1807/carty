// The cart page's rules that need no screen (src/lib/cart.ts): free-shipping progress from the
// server's summary, and what stops checkout.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { freeShippingStatus, checkoutBlockers } = await import('../src/lib/cart.ts');

const summary = (overrides = {}) => ({
  estimated: true, lines: [], subtotal: '600.00', shipping_fee: '50.00', tax: '0.00', tax_inclusive: true, total: '650.00',
  free_shipping_threshold: '1000.00', free_shipping_remaining: '400.00', ...overrides,
});

describe('freeShippingStatus', () => {
  it('shows how far the subtotal is towards the threshold', () => {
    assert.deepEqual(freeShippingStatus(summary()), { offersFreeShipping: true, qualifiesForFreeShipping: false, progress: 60 });
  });

  it('qualifies once nothing remains, and caps the bar at 100', () => {
    const status = freeShippingStatus(summary({ subtotal: '1500.00', free_shipping_remaining: '0.00' }));
    assert.equal(status.qualifiesForFreeShipping, true);
    assert.equal(status.progress, 100);
  });

  it('offers nothing when the store has no threshold, or before the cart is priced', () => {
    assert.deepEqual(freeShippingStatus(summary({ free_shipping_threshold: null, free_shipping_remaining: null })),
      { offersFreeShipping: false, qualifiesForFreeShipping: false, progress: 100 });
    assert.equal(freeShippingStatus(null).offersFreeShipping, false);
  });
});

describe('checkoutBlockers', () => {
  it('reads unavailable lines and changed prices from the cart or its lines', () => {
    assert.deepEqual(checkoutBlockers(null, []), { hasUnavailableItems: false, hasPriceChanges: false });
    assert.equal(checkoutBlockers(null, [{ is_available: false }]).hasUnavailableItems, true);
    assert.equal(checkoutBlockers(null, [{ price_changed: true }]).hasPriceChanges, true);
    assert.deepEqual(checkoutBlockers({ has_unavailable_items: true, has_price_changes: true }, []),
      { hasUnavailableItems: true, hasPriceChanges: true });
  });
});
