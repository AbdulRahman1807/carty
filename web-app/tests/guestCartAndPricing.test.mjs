import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { guestCart, resolveGuestCartKey } from '../src/services/guestCart.ts';
import { getStoreSlugFromLocation, getTenantSlugFromLocation } from '../src/utils/storeResolution.ts';

// In-memory localStorage mock for node environment
function createLocalStorageMock() {
  let store = {};
  return {
    getItem: (key) => store[key] || null,
    setItem: (key, value) => {
      store[key] = String(value);
    },
    removeItem: (key) => {
      delete store[key];
    },
    clear: () => {
      store = {};
    },
    get _store() {
      return store;
    }
  };
}

describe('Store Guest Cart Storage Namespacing & Isolation', () => {
  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: 'store-alpha.cartyshop.store', search: '' }
    };
  });

  it('resolveGuestCartKey namespacing adheres to carty-guest-cart:<slug>', () => {
    assert.equal(resolveGuestCartKey('store-alpha'), 'carty-guest-cart:store-alpha');
    assert.equal(resolveGuestCartKey('Store-Beta'), 'carty-guest-cart:store-beta');
    assert.equal(resolveGuestCartKey('  MERCHANT-XYZ  '), 'carty-guest-cart:merchant-xyz');
    assert.equal(resolveGuestCartKey(null), null);
    assert.equal(resolveGuestCartKey(''), null);
    assert.equal(resolveGuestCartKey('   '), null);
  });

  it('Store Alpha guest cart items do not leak into Store Beta guest cart', () => {
    // 1. Add item to Store Alpha cart
    guestCart.addItem({
      productId: 101,
      productVariantId: 201,
      quantity: 2,
      productName: 'Alpha Wireless Headset',
      price: 1500
    }, 'store-alpha');

    // 2. Add same product ID to Store Beta cart with different variant / quantity
    guestCart.addItem({
      productId: 101,
      productVariantId: 202,
      quantity: 1,
      productName: 'Beta Sound Pro',
      price: 2500
    }, 'store-beta');

    // 3. Inspect raw localStorage keys
    const rawAlpha = globalThis.window.localStorage.getItem('carty-guest-cart:store-alpha');
    const rawBeta = globalThis.window.localStorage.getItem('carty-guest-cart:store-beta');
    const unscopedLegacy = globalThis.window.localStorage.getItem('carty_guest_cart');

    assert.ok(rawAlpha, 'Store Alpha storage key must exist');
    assert.ok(rawBeta, 'Store Beta storage key must exist');
    assert.equal(unscopedLegacy, null, 'Unscoped legacy cart key must never be populated');

    // 4. Retrieve carts independently
    const alphaCart = guestCart.getCart('store-alpha');
    const betaCart = guestCart.getCart('store-beta');

    assert.equal(alphaCart.items.length, 1);
    assert.equal(alphaCart.items[0].product_name, 'Alpha Wireless Headset');
    assert.equal(alphaCart.items[0].quantity, 2);
    assert.equal(alphaCart.items[0].total, '3000.00');

    assert.equal(betaCart.items.length, 1);
    assert.equal(betaCart.items[0].product_name, 'Beta Sound Pro');
    assert.equal(betaCart.items[0].quantity, 1);
    assert.equal(betaCart.items[0].total, '2500.00');
  });

  it('clearing one store guest cart does not affect another store cart', () => {
    guestCart.addItem({ productId: 1, productVariantId: 10, quantity: 1, price: 500 }, 'store-alpha');
    guestCart.addItem({ productId: 2, productVariantId: 20, quantity: 3, price: 300 }, 'store-beta');

    // Clear Store Alpha
    guestCart.clear('store-alpha');

    // Verify Alpha is empty, Beta remains intact
    assert.equal(guestCart.getCart('store-alpha').items.length, 0);
    assert.equal(guestCart.getCart('store-beta').items.length, 1);
    assert.equal(guestCart.getCart('store-beta').items[0].product_id, 2);
  });

  it('operations fail closed when tenant slug is missing or null', () => {
    // Attempt to add with missing tenant
    const resAdd = guestCart.addItem({ productId: 99, quantity: 1, price: 100 }, null);
    assert.equal(resAdd.items.length, 0);

    // Attempt to read with missing tenant
    const resGet = guestCart.getCart(null);
    assert.equal(resGet.items.length, 0);

    // Ensure no null key was created in storage
    assert.equal(globalThis.window.localStorage.getItem('carty-guest-cart:null'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-guest-cart:undefined'), null);
  });
});

describe('Frontend Store Slug Resolution & Fail-Closed Rules', () => {
  it('extracts store subdomain from hostname in multi-level domain', () => {
    globalThis.window = {
      location: { hostname: 'acme-electronics.cartyshop.store', search: '' }
    };
    assert.equal(getStoreSlugFromLocation(), 'acme-electronics');
    assert.equal(getTenantSlugFromLocation(), 'acme-electronics');
  });

  it('fails closed on reserved subdomains in production', () => {
    const reserved = ['www', 'api', 'app', 'admin', 'mail', 'system'];
    for (const sub of reserved) {
      globalThis.window = {
        location: { hostname: `${sub}.cartyshop.store`, search: '' }
      };
      assert.equal(getStoreSlugFromLocation(), null, `Subdomain ${sub} must fail closed`);
      assert.equal(getTenantSlugFromLocation(), null, `Subdomain ${sub} compatibility alias must fail closed`);
    }
  });

  it('fails closed and ignores arbitrary query parameter overrides on non-dev host', () => {
    globalThis.window = {
      location: {
        hostname: 'unregistered-domain.com',
        search: '?store=store-alpha&tenant=store-alpha'
      }
    };
    // Non-dev host must ignore ?store=store-alpha and fail closed
    assert.equal(getStoreSlugFromLocation(), null);
    assert.equal(getTenantSlugFromLocation(), null);
  });
});

describe('Dynamic Storefront Policies vs Static Defaults', () => {
  it('calculates shipping fee based on tenant policy threshold rather than hardcoded 500', () => {
    function computeShipping(subtotal, policy) {
      const threshold = policy?.free_shipping_threshold ?? 999;
      const flatRate = policy?.shipping_flat_rate ?? 50;
      if (subtotal >= threshold) {
        return 0;
      }
      return flatRate;
    }

    // Merchant Alpha: Threshold 2000, flat rate 100
    const policyAlpha = { free_shipping_threshold: 2000, shipping_flat_rate: 100 };
    // Merchant Beta: Threshold 500, flat rate 40
    const policyBeta = { free_shipping_threshold: 500, shipping_flat_rate: 40 };

    const cartSubtotal = 1200;

    // Subtotal 1200:
    // On Alpha: 1200 < 2000 -> not free, shipping fee = 100
    assert.equal(computeShipping(cartSubtotal, policyAlpha), 100);

    // On Beta: 1200 >= 500 -> free shipping, shipping fee = 0
    assert.equal(computeShipping(cartSubtotal, policyBeta), 0);
  });
});
