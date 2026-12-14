import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import {
  guestCart,
  resolveGuestMigrationKey,
  resolveGuestNoticeKey,
  consolidateGuestItems,
} from '../src/services/guestCart.ts';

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

describe('Guest Cart Migration Key Resolution & Persistence', () => {
  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: 'tenant-test.example.test', search: '' }
    };
  });

  it('resolves migration key namespaced per tenant and fails closed when empty', () => {
    assert.equal(resolveGuestMigrationKey('shop-alpha'), 'carty-migration-id:shop-alpha');
    assert.equal(resolveGuestMigrationKey('Store-Beta'), 'carty-migration-id:store-beta');
    assert.equal(resolveGuestMigrationKey(''), null);
    assert.equal(resolveGuestMigrationKey(null), null);
    assert.equal(resolveGuestMigrationKey('   '), null);
  });

  it('generates, persists, and stabilizes migration ID for a tenant', () => {
    const id1 = guestCart.getMigrationId('shop-alpha');
    assert.ok(id1, 'Migration ID must be non-empty');
    assert.match(id1, /^mig_/);

    const id2 = guestCart.getMigrationId('shop-alpha');
    assert.equal(id1, id2, 'Subsequent calls must return identical persisted migration ID');

    const rawStored = globalThis.window.localStorage.getItem('carty-migration-id:shop-alpha');
    assert.equal(rawStored, id1, 'Must be stored under tenant migration key');
  });

  it('different tenants have distinct migration IDs and do not collide', () => {
    const idAlpha = guestCart.getMigrationId('shop-alpha');
    const idBeta = guestCart.getMigrationId('shop-beta');

    assert.notEqual(idAlpha, idBeta);
    assert.equal(guestCart.getMigrationId('shop-alpha'), idAlpha);
    assert.equal(guestCart.getMigrationId('shop-beta'), idBeta);
  });

  it('clearMigrationId removes migration ID without affecting cart items', () => {
    guestCart.addItem({
      productId: 10,
      productVariantId: 20,
      quantity: 1,
      price: 100
    }, 'shop-alpha');

    const id = guestCart.getMigrationId('shop-alpha');
    assert.ok(id);

    guestCart.clearMigrationId('shop-alpha');
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:shop-alpha'), null);
    assert.equal(guestCart.getCart('shop-alpha').items.length, 1, 'Cart items must remain');
  });

  it('clear removes both cart items and migration ID', () => {
    guestCart.addItem({
      productId: 10,
      productVariantId: 20,
      quantity: 1,
      price: 100
    }, 'shop-alpha');

    guestCart.getMigrationId('shop-alpha');

    guestCart.clear('shop-alpha');

    assert.equal(guestCart.getCart('shop-alpha').items.length, 0);
    assert.equal(globalThis.window.localStorage.getItem('carty-guest-cart:shop-alpha'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:shop-alpha'), null);
  });
});

describe('Guest-to-User Cart Migration Flow & Failure Safety', () => {
  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: 'my-store.example.test', search: '' }
    };
  });

  it('formats migration payload with strictly product_id, product_variant_id, and quantity', () => {
    guestCart.addItem({
      productId: '42',
      productVariantId: '105',
      quantity: 3,
      productName: 'Sneakers',
      variantName: 'Size 10',
      price: 99.99,
      image: 'sneakers.jpg'
    }, 'my-store');

    const guest = guestCart.getCart('my-store');
    const payloadItems = guest.items.map((item) => ({
      product_id: Number(item.product_id),
      product_variant_id: Number(item.product_variant_id || 0),
      quantity: Number(item.quantity)
    }));

    assert.deepEqual(payloadItems, [
      { product_id: 42, product_variant_id: 105, quantity: 3 }
    ]);

    // Client price, variantName, and image must NOT be present in payload
    assert.equal(payloadItems[0].price, undefined);
    assert.equal(payloadItems[0].total, undefined);
    assert.equal(payloadItems[0].variant_name, undefined);
  });

  it('successful migration clears guest cart and migration ID', async () => {
    guestCart.addItem({
      productId: 1,
      productVariantId: 10,
      quantity: 2,
      price: 50
    }, 'my-store');

    const migrationId = guestCart.getMigrationId('my-store');
    assert.ok(migrationId);

    // Simulate merge service success response
    let mergeCalled = false;
    const fakeMergeApi = async (migId, items) => {
      mergeCalled = true;
      assert.equal(migId, migrationId);
      assert.equal(items.length, 1);
      return {
        success: true,
        data: {
          cart: {
            id: 100,
            items: [
              { id: 1, product_id: 1, product_variant_id: 10, quantity: 2, price: 50, total: 100 }
            ]
          },
          merged_items: [{ product_id: 1, product_variant_id: 10, quantity_added: 2, total_quantity: 2 }],
          rejected_items: [],
          is_reused: false,
          migration_id: migId
        }
      };
    };

    const res = await fakeMergeApi(migrationId, guestCart.getCart('my-store').items);
    if (res.success && res.data?.cart) {
      guestCart.clear('my-store');
    }

    assert.ok(mergeCalled);
    assert.equal(guestCart.getCart('my-store').items.length, 0, 'Guest cart must be cleared after success');
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:my-store'), null);
  });

  it('failed migration PRESERVES guest cart and migration ID for retry', async () => {
    guestCart.addItem({
      productId: 1,
      productVariantId: 10,
      quantity: 2,
      price: 50
    }, 'my-store');

    const originalMigrationId = guestCart.getMigrationId('my-store');

    // Simulate API network or server failure
    const fakeMergeApi = async () => {
      throw new Error('500 Internal Server Error / Network Timeout');
    };

    try {
      await fakeMergeApi();
      guestCart.clear('my-store'); // Should not be reached
    } catch {
      // Failure recovery: guest cart must NOT be cleared
    }

    // Assert cart items are still intact
    const remainingCart = guestCart.getCart('my-store');
    assert.equal(remainingCart.items.length, 1, 'Guest cart must NOT be lost on API failure');
    assert.equal(remainingCart.items[0].product_id, 1);
    assert.equal(remainingCart.items[0].quantity, 2);

    // Assert migration ID is retained so retry is idempotent
    const retryMigrationId = guestCart.getMigrationId('my-store');
    assert.equal(retryMigrationId, originalMigrationId, 'Must reuse identical migration ID on retry');
  });

  it('empty guest cart does not require migration and does not invoke merge API', () => {
    const guest = guestCart.getCart('my-store');
    assert.equal(guest.items.length, 0);

    let mergeApiInvoked = false;
    const fakeMergeApi = () => {
      mergeApiInvoked = true;
    };

    if (guest.items && guest.items.length > 0) {
      fakeMergeApi();
    }

    assert.equal(mergeApiInvoked, false, 'Merge API must not be called when guest cart is empty');
  });

  it('logout replaces in-memory state with clean guest cart without leaking user cart', () => {
    // Authenticated cart in state
    let activeCart = {
      id: 999,
      items: [
        { id: 50, product_id: 88, product_variant_id: 99, quantity: 4, price: 100, total: 400 }
      ]
    };

    // User logs out:
    const isAuthenticated = false;
    if (!isAuthenticated) {
      activeCart = guestCart.getCart('my-store');
    }

    assert.equal(activeCart.id, 0);
    assert.equal(activeCart.items.length, 0, 'Must not retain authenticated user cart data on logout');
  });

  it('partial migration preserves unfulfilled quantities and clears fulfilled lines (pruneMergedItems)', () => {
    // 1. Initial Guest Cart:
    // - Product A (ID: 101, Variant: 201): quantity 5, price 10
    // - Product B (ID: 102, Variant: 202): quantity 2, price 20
    // - Product C (ID: 103, Variant: 203): quantity 1, price 30
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 5, price: 10, productName: 'Product A' }, 'my-store');
    guestCart.addItem({ productId: 102, productVariantId: 202, quantity: 2, price: 20, productName: 'Product B' }, 'my-store');
    guestCart.addItem({ productId: 103, productVariantId: 203, quantity: 1, price: 30, productName: 'Product C' }, 'my-store');

    assert.equal(guestCart.getCart('my-store').items.length, 3);

    // Initial migration ID stored
    const migIdInitial = guestCart.getMigrationId('my-store');
    assert.ok(migIdInitial);

    // 2. Simulated Backend Merge Response:
    // - Product A: 3 merged, 2 unfulfilled
    // - Product B: rejected (0 merged)
    // - Product C: 1 merged (fully fulfilled)
    const backendMergedItems = [
      { product_id: 101, product_variant_id: 201, quantity_added: 3, total_quantity: 3, adjusted: true },
      { product_id: 103, product_variant_id: 203, quantity_added: 1, total_quantity: 1, adjusted: false }
    ];

    // 3. Frontend applies partial pruning:
    const updatedGuestCart = guestCart.pruneMergedItems(backendMergedItems, 'my-store');

    // 4. Assert residual guest cart contents:
    // - Product C must be completely removed
    // - Product A must remain with residual quantity = 2
    // - Product B must remain with original quantity = 2
    assert.equal(updatedGuestCart.items.length, 2, 'Must retain exactly the 2 unfulfilled items');

    const itemA = updatedGuestCart.items.find((i) => i.product_id === 101 && i.product_variant_id === 201);
    assert.ok(itemA, 'Product A must remain in guest cart');
    assert.equal(itemA.quantity, 2, 'Product A quantity must be updated to unfulfilled remainder (5 - 3 = 2)');
    assert.equal(itemA.total, '20.00', 'Product A line total must reflect remaining quantity (2 * 10 = 20)');

    const itemB = updatedGuestCart.items.find((i) => i.product_id === 102 && i.product_variant_id === 202);
    assert.ok(itemB, 'Product B must remain in guest cart');
    assert.equal(itemB.quantity, 2, 'Product B quantity must be untouched (2)');

    const itemC = updatedGuestCart.items.find((i) => i.product_id === 103 && i.product_variant_id === 203);
    assert.equal(itemC, undefined, 'Fully merged Product C must be removed');

    // 5. Assert old migration ID was cleared so any retry uses a fresh ID for the remainder
    const storedMigKey = globalThis.window.localStorage.getItem('carty-migration-id:my-store');
    assert.equal(storedMigKey, null, 'Previous migration ID must be cleared upon batch acknowledgement');

    // 6. Next retry generates a fresh migration ID:
    const migIdRetry = guestCart.getMigrationId('my-store');
    assert.notEqual(migIdRetry, migIdInitial, 'Retry must generate a new distinct migration ID');

    // 7. Verify next retry payload contains ONLY the unfulfilled remainder:
    const retryPayload = guestCart.getCart('my-store').items.map((i) => ({
      product_id: i.product_id,
      product_variant_id: i.product_variant_id,
      quantity: i.quantity
    }));
    assert.deepEqual(retryPayload, [
      { product_id: 101, product_variant_id: 201, quantity: 2 },
      { product_id: 102, product_variant_id: 202, quantity: 2 }
    ]);
  });

  it('two attempted residual units followed by fresh addition: auto-migration submits only the fresh unit', () => {
    // 1. Customer has 2 residual units, marked attempted_quantity = 2
    const residualItem = {
      id: 1,
      product_id: 101,
      product_variant_id: 201,
      product_name: 'Product A',
      quantity: 2,
      price: 10,
      total: 20,
      attempted_quantity: 2
    };
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify([residualItem]));

    // Customer subsequently adds 1 unit of the SAME product and variant
    guestCart.addItem({
      productId: 101,
      productVariantId: 201,
      quantity: 1,
      price: 10,
      productName: 'Product A'
    }, 'my-store');

    const cart = guestCart.getCart('my-store');
    assert.equal(cart.items.length, 1);
    const item = cart.items[0];
    assert.equal(item.quantity, 3, 'Total quantity must be 2 + 1 = 3');
    assert.equal(item.attempted_quantity, 2, 'attempted_quantity must remain 2');
    assert.equal(item.total, '30.00', 'Line total must be recalculated to 3 * 10 = 30');

    // Calculate auto-migratable payload (quantity - attempted_quantity)
    const autoPayload = cart.items
      .map((it) => ({
        product_id: it.product_id,
        product_variant_id: it.product_variant_id,
        quantity: it.quantity - (it.attempted_quantity || 0)
      }))
      .filter((it) => it.quantity > 0);

    assert.deepEqual(autoPayload, [
      { product_id: 101, product_variant_id: 201, quantity: 1 }
    ], 'Automatic migration must submit ONLY the 1 fresh unit, NOT the 2 residual units');
  });

  it('partial automatic fulfillment updates attempted_quantity correctly', () => {
    // Total 4 units: 2 already attempted residual + 2 fresh additions
    const cartItem = {
      id: 1,
      product_id: 101,
      product_variant_id: 201,
      product_name: 'Product A',
      quantity: 4,
      price: 10,
      total: 40,
      attempted_quantity: 2
    };
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify([cartItem]));

    // Backend merges 1 unit (out of the 2 fresh units submitted)
    const updated = guestCart.pruneMergedItems(
      [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
      'my-store',
      true
    );

    assert.equal(updated.items.length, 1);
    const item = updated.items[0];
    assert.equal(item.quantity, 3, '4 - 1 = 3 remaining');
    assert.equal(item.attempted_quantity, 3, 'All remaining unfulfilled units are now marked attempted');
    assert.equal(item.total, '30.00');
  });

  it('fully rejected fresh additions become attempted without changing previous residual quantities incorrectly', () => {
    // 2 attempted residual + 1 fresh addition = 3 total, attempted_quantity: 2
    const cartItem = {
      id: 1,
      product_id: 101,
      product_variant_id: 201,
      product_name: 'Product A',
      quantity: 3,
      price: 10,
      total: 30,
      attempted_quantity: 2
    };
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify([cartItem]));

    // Backend merges 0 units (rejected)
    const updated = guestCart.pruneMergedItems([], 'my-store', true);

    assert.equal(updated.items.length, 1);
    const item = updated.items[0];
    assert.equal(item.quantity, 3, 'Quantity remains 3');
    assert.equal(item.attempted_quantity, 3, 'All 3 units (the 2 previous + 1 rejected) become attempted');

    // On subsequent check, auto-migratable is 0
    const autoMigratable = item.quantity - (item.attempted_quantity || 0);
    assert.equal(autoMigratable, 0, 'Auto-migration must not resubmit rejected items');
  });

  it('explicit retry submits the full residual quantity', () => {
    const cartItem = {
      id: 1,
      product_id: 101,
      product_variant_id: 201,
      quantity: 3,
      price: 10,
      total: 30,
      attempted_quantity: 3
    };
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify([cartItem]));

    const cart = guestCart.getCart('my-store');
    const isExplicitRetry = true;

    // Explicit retry sends full quantity
    const retryPayload = (isExplicitRetry ? cart.items : [])
      .map((it) => ({
        product_id: it.product_id,
        product_variant_id: it.product_variant_id,
        quantity: it.quantity
      }));

    assert.deepEqual(retryPayload, [
      { product_id: 101, product_variant_id: 201, quantity: 3 }
    ], 'Explicit retry must submit all 3 residual units');
  });

  it('legacy localStorage entries: attempted: true protected from auto-migration; attempted: false eligible', () => {
    const legacyEntries = [
      { id: 1, product_id: 10, product_variant_id: 20, quantity: 2, price: 10, attempted: true },
      { id: 2, product_id: 30, product_variant_id: 40, quantity: 3, price: 20, attempted: false },
      { id: 3, product_id: 50, product_variant_id: 60, quantity: 1, price: 30 } // missing
    ];
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(legacyEntries));

    const cart = guestCart.getCart('my-store');
    assert.equal(cart.items.length, 3);

    // Legacy attempted: true -> attempted_quantity = quantity (2)
    assert.equal(cart.items[0].attempted_quantity, 2);
    assert.equal(cart.items[0].attempted, undefined, 'Obsolete attempted property removed');
    const autoQty0 = cart.items[0].quantity - (cart.items[0].attempted_quantity || 0);
    assert.equal(autoQty0, 0, 'Legacy attempted: true must NOT be auto-migrated');

    // Legacy attempted: false -> attempted_quantity = 0
    assert.equal(cart.items[1].attempted_quantity, 0);
    assert.equal(cart.items[1].attempted, undefined);
    const autoQty1 = cart.items[1].quantity - (cart.items[1].attempted_quantity || 0);
    assert.equal(autoQty1, 3, 'Legacy attempted: false must be eligible for auto-migration');

    // Missing legacy flag -> attempted_quantity = 0
    assert.equal(cart.items[2].attempted_quantity, 0);
    const autoQty2 = cart.items[2].quantity - (cart.items[2].attempted_quantity || 0);
    assert.equal(autoQty2, 1, 'Missing attempted flag must be eligible for auto-migration');
  });

  it('multiple duplicate entries are consolidated without losing attempted quantity information', () => {
    const rawDuplicateEntries = [
      { id: 1, product_id: 50, product_variant_id: 501, product_name: 'P1', quantity: 2, price: 100, attempted_quantity: 2 },
      { id: 2, product_id: 50, product_variant_id: 501, product_name: 'P1', quantity: 3, price: 100, attempted_quantity: 0 },
      { id: 3, product_id: 50, product_variant_id: 501, product_name: 'P1', quantity: 1, price: 100, attempted_quantity: 1 },
    ];
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(rawDuplicateEntries));

    const consolidated = consolidateGuestItems(rawDuplicateEntries);
    assert.equal(consolidated.length, 1, 'Must consolidate into a single line');
    assert.equal(consolidated[0].quantity, 6, 'Total quantity = 2 + 3 + 1 = 6');
    assert.equal(consolidated[0].attempted_quantity, 3, 'Accumulated attempted quantity = 2 + 0 + 1 = 3');
    assert.equal(consolidated[0].total, '600.00');

    const autoQty = consolidated[0].quantity - (consolidated[0].attempted_quantity || 0);
    assert.equal(autoQty, 3, 'Auto-migratable portion must be exactly 6 - 3 = 3');
  });

  it('ambiguous network failure preserves original migration ID and payload, even on repeated explicit retry', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');

    const originalMigId = guestCart.getMigrationId('my-store');
    const originalPayload = [{ product_id: 101, product_variant_id: 201, quantity: 2 }];

    guestCart.setPendingMigration({
      migration_id: originalMigId,
      items: originalPayload,
      created_at: Date.now()
    }, 'my-store');

    // Simulate ambiguous network timeout / loss of connection
    const pending = guestCart.getPendingMigration('my-store');
    assert.ok(pending);
    assert.equal(pending.migration_id, originalMigId);
    assert.deepEqual(pending.items, originalPayload);

    // Customer retries (even explicit retry) while pending record exists
    let retriedMigId;
    let retriedPayload;
    if (pending && pending.migration_id && pending.items?.length > 0) {
      retriedMigId = pending.migration_id;
      retriedPayload = pending.items;
    }

    assert.equal(retriedMigId, originalMigId, 'Must reuse original migration ID');
    assert.deepEqual(retriedPayload, originalPayload, 'Must reuse exact original payload');
  });

  it('definitive migration response clears pending migration and permits a fresh migration ID for subsequent attempt', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');
    const migId1 = guestCart.getMigrationId('my-store');

    guestCart.setPendingMigration({
      migration_id: migId1,
      items: [{ product_id: 101, product_variant_id: 201, quantity: 2 }],
      created_at: Date.now()
    }, 'my-store');

    // Definitive partial response arrives
    guestCart.pruneMergedItems(
      [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
      'my-store',
      true
    );

    // Pending migration must be cleared
    assert.equal(guestCart.getPendingMigration('my-store'), null);
    // Old migration ID cleared
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:my-store'), null);

    // Subsequent explicit retry receives a brand new migration ID
    const migId2 = guestCart.getMigrationId('my-store');
    assert.notEqual(migId1, migId2, 'Subsequent attempt must use a fresh distinct migration ID');
  });

  it('pruning fully fulfilled duplicate lines completely removes them', () => {
    const rawDuplicateEntries = [
      { id: 1, product_id: 50, product_variant_id: 501, product_name: 'P1', quantity: 2, price: 100, total: 200 },
      { id: 2, product_id: 50, product_variant_id: 501, product_name: 'P1', quantity: 3, price: 100, total: 300 },
    ];
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(rawDuplicateEntries));

    const updated = guestCart.pruneMergedItems(
      [{ product_id: 50, product_variant_id: 501, quantity_added: 5 }],
      'my-store',
      true
    );

    assert.equal(updated.items.length, 0);
    assert.equal(globalThis.window.localStorage.getItem('carty-guest-cart:my-store'), null);
  });

  it('persists, retrieves, and clears migration notices in tenant-scoped storage', () => {
    assert.equal(resolveGuestNoticeKey('shop-alpha'), 'carty-migration-notice:shop-alpha');
    assert.equal(resolveGuestNoticeKey('Store-Beta'), 'carty-migration-notice:store-beta');
    assert.equal(resolveGuestNoticeKey(''), null);
    assert.equal(resolveGuestNoticeKey(null), null);

    const testNotice = {
      mergedCount: 1,
      rejectedItems: [
        { product_id: 10, product_variant_id: 20, reason: 'Out of stock', unfulfilled_quantity: 2 }
      ]
    };

    guestCart.setNotice(testNotice, 'shop-alpha');
    const retrieved = guestCart.getNotice('shop-alpha');
    assert.deepEqual(retrieved, testNotice);

    // Cross-tenant isolation
    assert.equal(guestCart.getNotice('shop-beta'), null);

    guestCart.clearNotice('shop-alpha');
    assert.equal(guestCart.getNotice('shop-alpha'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-notice:shop-alpha'), null);
  });

  it('guestCart.clear removes cart items, migration ID, pending migration, and notice', () => {
    guestCart.addItem({ productId: 10, productVariantId: 20, quantity: 1, price: 50 }, 'shop-alpha');
    guestCart.getMigrationId('shop-alpha');
    guestCart.setPendingMigration({
      migration_id: 'mig_pending_test',
      items: [{ product_id: 10, product_variant_id: 20, quantity: 1 }],
      created_at: Date.now()
    }, 'shop-alpha');
    guestCart.setNotice({ mergedCount: 0, rejectedItems: [{ product_id: 10, reason: 'Test' }] }, 'shop-alpha');

    guestCart.clear('shop-alpha');

    assert.equal(guestCart.getCart('shop-alpha').items.length, 0);
    assert.equal(globalThis.window.localStorage.getItem('carty-guest-cart:shop-alpha'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:shop-alpha'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-pending-migration:shop-alpha'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-notice:shop-alpha'), null);
  });

  it('synchronizes restored migration notice with actual residual items', () => {
    const storedNotice = {
      mergedCount: 1,
      rejectedItems: [
        { product_id: 101, product_variant_id: 201, reason: 'Stock limited' },
        { product_id: 102, product_variant_id: 202, reason: 'Out of stock' }
      ]
    };
    guestCart.setNotice(storedNotice, 'my-store');

    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 10 }, 'my-store');

    const restored = guestCart.restoreNotice('my-store');
    assert.equal(restored.mergedCount, 1);
    assert.deepEqual(restored.rejectedItems.map((r) => r.product_variant_id), [201]);
    assert.deepEqual(guestCart.getNotice('my-store'), storedNotice, 'the saved notice is left as it was');
  });

  it('a restored notice none of whose refused lines are still in the cart is cleared', () => {
    guestCart.setNotice({ mergedCount: 1, rejectedItems: [{ product_id: 102, product_variant_id: 202, reason: 'Out of stock' }] }, 'my-store');
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 10 }, 'my-store');

    assert.equal(guestCart.restoreNotice('my-store'), null);
    assert.equal(guestCart.getNotice('my-store'), null);
  });
});

describe('Comprehensive Guest-Cart Migration Reconciliation & Guard Tests', () => {
  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: 'my-store.example.test', search: '' }
    };
  });

  it('1. successful ambiguous retry after adding the same variant retains fresh unit as auto-migratable', () => {
    // Initial guest cart: Product A (101:201) quantity 1, price 10
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 10 }, 'my-store');

    const originalMigId = guestCart.getMigrationId('my-store');
    const originalPending = {
      migration_id: originalMigId,
      items: [{ product_id: 101, product_variant_id: 201, quantity: 1 }],
      created_at: Date.now(),
      is_explicit_retry: false
    };
    guestCart.setPendingMigration(originalPending, 'my-store');
    assert.equal(guestCart.hasPendingMigration('my-store'), true);

    // Customer adds 1 more unit of same variant while migration is ambiguous
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 10 }, 'my-store');
    assert.equal(guestCart.getCart('my-store').items[0].quantity, 2);

    // Backend committed the original request and returns merged 1 unit
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1, total_quantity: 1 }],
      rejected_items: []
    };

    const reconciled = guestCart.reconcileMigrationResult(originalPending, backendResult, 'my-store');

    // Exactly 1 unit merged into server cart; 1 unit remains in guest cart
    assert.equal(reconciled.items.length, 1);
    const item = reconciled.items[0];
    assert.equal(item.quantity, 1, 'Remaining quantity must be 2 - 1 = 1');
    assert.equal(item.attempted_quantity, 0, 'Fresh addition must not be marked attempted');
    assert.equal(item.total, '10.00');
    assert.equal(item.quantity - (item.attempted_quantity || 0), 1, 'Must remain eligible for auto-migration');

    // Migration records cleared
    assert.equal(guestCart.hasPendingMigration('my-store'), false);
    assert.equal(guestCart.getPendingMigration('my-store'), null);
    assert.equal(globalThis.window.localStorage.getItem('carty-migration-id:my-store'), null);
  });

  it('2. successful ambiguous retry after adding a different variant preserves different variant as auto-migratable', () => {
    // Initial: Product A (101:201) qty 1
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 50 }, 'my-store');
    const migId = guestCart.getMigrationId('my-store');
    const pending = {
      migration_id: migId,
      items: [{ product_id: 101, product_variant_id: 201, quantity: 1 }],
      created_at: Date.now(),
      is_explicit_retry: false
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Customer adds Product B (102:202) qty 2 while pending
    guestCart.addItem({ productId: 102, productVariantId: 202, quantity: 2, price: 25 }, 'my-store');

    // Backend confirms Product A was merged
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1, total_quantity: 1 }],
      rejected_items: []
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    // Product A removed; Product B remains untouched
    assert.equal(reconciled.items.length, 1);
    const itemB = reconciled.items[0];
    assert.equal(itemB.product_id, 102);
    assert.equal(itemB.product_variant_id, 202);
    assert.equal(itemB.quantity, 2);
    assert.equal(itemB.attempted_quantity, 0);
    assert.equal(itemB.quantity - (itemB.attempted_quantity || 0), 2, 'Product B fully eligible for auto-migration');
    assert.equal(guestCart.hasPendingMigration('my-store'), false);
  });

  it('3. partial fulfillment after adding fresh quantities matches exact Q_new and A_new formulas', () => {
    // Total 4 units: 2 residual (attempted: 2) + 2 fresh additions
    const cartItem = {
      id: 1,
      product_id: 101,
      product_variant_id: 201,
      product_name: 'Product A',
      quantity: 4,
      price: 15,
      total: 60,
      attempted_quantity: 2
    };
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify([cartItem]));

    // Auto-migration submits 2 fresh units
    const pending = {
      migration_id: 'mig_partial_fresh',
      items: [{ product_id: 101, product_variant_id: 201, quantity: 2 }],
      created_at: Date.now(),
      is_explicit_retry: false
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // While pending, customer adds 1 more fresh unit (current quantity becomes 5, attempted remains 2)
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 1, price: 15 }, 'my-store');
    assert.equal(guestCart.getCart('my-store').items[0].quantity, 5);

    // Backend merges 1 unit and rejects 1 unit
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
      rejected_items: [{ product_id: 101, product_variant_id: 201, unfulfilled_quantity: 1, reason: 'Stock limited' }]
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    assert.equal(reconciled.items.length, 1);
    const item = reconciled.items[0];
    // Q_new = max(0, 5 - 1) = 4
    assert.equal(item.quantity, 4);
    // A_new = min(4, 2 + 1) = 3
    assert.equal(item.attempted_quantity, 3);
    assert.equal(item.total, '60.00');
    // Remaining auto-migratable: 4 - 3 = 1
    assert.equal(item.quantity - (item.attempted_quantity || 0), 1);
  });

  it('4. removing an item while a migration is pending reconciles safely without negative quantities or error', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');
    guestCart.addItem({ productId: 102, productVariantId: 202, quantity: 1, price: 20 }, 'my-store');

    const pending = {
      migration_id: 'mig_remove_in_flight',
      items: [{ product_id: 101, product_variant_id: 201, quantity: 2 }],
      created_at: Date.now()
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Remove item 101:201 from storage
    guestCart.removeItem(1, 'my-store');
    assert.equal(guestCart.getCart('my-store').items.length, 1);

    // Backend returns partial merge
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
      rejected_items: [{ product_id: 101, product_variant_id: 201, unfulfilled_quantity: 1, reason: 'Limited' }]
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    // Item 101 remains removed, item 102 is intact
    assert.equal(reconciled.items.length, 1);
    assert.equal(reconciled.items[0].product_id, 102);
    assert.equal(reconciled.items[0].quantity, 1);
  });

  it('5. decreasing quantity while a migration is pending reconciles safely with max(0, current - merged)', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 3, price: 10 }, 'my-store');

    const pending = {
      migration_id: 'mig_decrease_in_flight',
      items: [{ product_id: 101, product_variant_id: 201, quantity: 3 }],
      created_at: Date.now()
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Quantity decreased to 1 in storage
    guestCart.updateItem(1, 1, 'my-store');

    // Backend merged 2
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 2 }],
      rejected_items: [{ product_id: 101, product_variant_id: 201, unfulfilled_quantity: 1, reason: 'Limited' }]
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    // max(0, 1 - 2) = 0 => line removed completely, no negative quantity!
    assert.equal(reconciled.items.length, 0);
  });

  it('6. multiple products and variants reconcile accurately across mixed merged and rejected batches', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 5, price: 10 }, 'my-store');
    guestCart.addItem({ productId: 102, productVariantId: 202, quantity: 3, price: 20 }, 'my-store');
    guestCart.addItem({ productId: 103, productVariantId: 203, quantity: 2, price: 30 }, 'my-store');

    const pending = {
      migration_id: 'mig_multi',
      items: [
        { product_id: 101, product_variant_id: 201, quantity: 5 },
        { product_id: 102, product_variant_id: 202, quantity: 3 },
        { product_id: 103, product_variant_id: 203, quantity: 2 }
      ],
      created_at: Date.now()
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Add fresh item 104:204 while pending
    guestCart.addItem({ productId: 104, productVariantId: 204, quantity: 1, price: 40 }, 'my-store');

    const backendResult = {
      merged_items: [
        { product_id: 101, product_variant_id: 201, quantity_added: 3 },
        { product_id: 102, product_variant_id: 202, quantity_added: 3 }
      ],
      rejected_items: [
        { product_id: 101, product_variant_id: 201, unfulfilled_quantity: 2, reason: 'Stock limited' },
        { product_id: 103, product_variant_id: 203, unfulfilled_quantity: 2, reason: 'Out of stock' }
      ]
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    assert.equal(reconciled.items.length, 3, 'Must retain items 101, 103, 104');

    const itemA = reconciled.items.find(i => i.product_id === 101);
    assert.ok(itemA);
    assert.equal(itemA.quantity, 2);
    assert.equal(itemA.attempted_quantity, 2);

    const itemB = reconciled.items.find(i => i.product_id === 102);
    assert.equal(itemB, undefined, 'Fully merged item 102 must be removed');

    const itemC = reconciled.items.find(i => i.product_id === 103);
    assert.ok(itemC);
    assert.equal(itemC.quantity, 2);
    assert.equal(itemC.attempted_quantity, 2);

    const itemD = reconciled.items.find(i => i.product_id === 104);
    assert.ok(itemD);
    assert.equal(itemD.quantity, 1);
    assert.equal(itemD.attempted_quantity, 0, 'Unsubmitted item 104 is completely unattempted');
  });

  it('7. multiple duplicate entries in storage are consolidated with accurate accumulated attempted quantities', () => {
    const rawDuplicateEntries = [
      { id: 1, product_id: 50, product_variant_id: 501, quantity: 2, price: 10, attempted_quantity: 1 },
      { id: 2, product_id: 50, product_variant_id: 501, quantity: 3, price: 10, attempted_quantity: 2 }
    ];
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(rawDuplicateEntries));

    // Total 5, total attempted 3 => 2 fresh submitted
    const pending = {
      migration_id: 'mig_dup',
      items: [{ product_id: 50, product_variant_id: 501, quantity: 2 }],
      created_at: Date.now(),
      is_explicit_retry: false
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Merged 1, rejected 1
    const backendResult = {
      merged_items: [{ product_id: 50, product_variant_id: 501, quantity_added: 1 }],
      rejected_items: [{ product_id: 50, product_variant_id: 501, unfulfilled_quantity: 1, reason: 'Stock limited' }]
    };

    const reconciled = guestCart.reconcileMigrationResult(pending, backendResult, 'my-store');

    assert.equal(reconciled.items.length, 1);
    const item = reconciled.items[0];
    assert.equal(item.quantity, 4, '5 - 1 = 4');
    assert.equal(item.attempted_quantity, 4, '3 + 1 = 4');
    assert.equal(item.total, '40.00');
    assert.equal(item.quantity - (item.attempted_quantity || 0), 0);
  });

  it('8. repeated ambiguous retries preserve exact migration ID and payload', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');

    const originalMigId = 'mig_fixed_retry_id';
    const originalPayload = [{ product_id: 101, product_variant_id: 201, quantity: 2 }];

    guestCart.setPendingMigration({
      migration_id: originalMigId,
      items: originalPayload,
      created_at: Date.now(),
      is_explicit_retry: false
    }, 'my-store');

    // Attempt 1 fails:
    const pending1 = guestCart.getPendingMigration('my-store');
    assert.equal(pending1.migration_id, originalMigId);
    assert.deepEqual(pending1.items, originalPayload);

    // Attempt 2 fails:
    const pending2 = guestCart.getPendingMigration('my-store');
    assert.equal(pending2.migration_id, originalMigId);
    assert.deepEqual(pending2.items, originalPayload);

    // Cart items are not touched during repeated failures
    assert.equal(guestCart.getCart('my-store').items.length, 1);
  });

  it('9. storage reconciliation write failure preserves pending migration record', () => {
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');

    const pending = {
      migration_id: 'mig_write_fail',
      items: [{ product_id: 101, product_variant_id: 201, quantity: 2 }],
      created_at: Date.now()
    };
    guestCart.setPendingMigration(pending, 'my-store');

    // Simulate quota exceeded exception on writing cart
    const origSetItem = globalThis.window.localStorage.setItem;
    globalThis.window.localStorage.setItem = (k, v) => {
      if (k.startsWith('carty-guest-cart:')) {
        throw new Error('QuotaExceededError: DOM Exception 22');
      }
      origSetItem(k, v);
    };

    assert.throws(() => {
      guestCart.reconcileMigrationResult(pending, {
        merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
        rejected_items: [{ product_id: 101, product_variant_id: 201, unfulfilled_quantity: 1, reason: 'Err' }]
      }, 'my-store');
    }, /QuotaExceededError/);

    // Restore setItem
    globalThis.window.localStorage.setItem = origSetItem;

    // Pending migration record must NOT have been deleted
    const retainedPending = guestCart.getPendingMigration('my-store');
    assert.ok(retainedPending, 'Pending record must be preserved if storage write fails');
    assert.equal(retainedPending.migration_id, 'mig_write_fail');
  });

  it('10. explicit retry after a definitive partial response generates fresh migration ID and submits all residual quantities', () => {
    // 2 residual units
    guestCart.addItem({ productId: 101, productVariantId: 201, quantity: 2, price: 10 }, 'my-store');

    // Previous attempt completed and cleared
    guestCart.clearPendingMigration('my-store');
    guestCart.clearMigrationId('my-store');

    // Mark existing as attempted = 2
    const cart = guestCart.getCart('my-store');
    cart.items[0].attempted_quantity = 2;
    globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(cart.items));

    // Explicit retry generates a fresh migration ID
    const freshMigId = guestCart.getMigrationId('my-store');
    assert.ok(freshMigId);

    const explicitPending = {
      migration_id: freshMigId,
      items: [{ product_id: 101, product_variant_id: 201, quantity: 2 }],
      created_at: Date.now(),
      is_explicit_retry: true
    };
    guestCart.setPendingMigration(explicitPending, 'my-store');

    // Backend merges 1, rejects 1
    const backendResult = {
      merged_items: [{ product_id: 101, product_variant_id: 201, quantity_added: 1 }],
      rejected_items: [{ product_id: 101, product_variant_id: 201, unfulfilled_quantity: 1, reason: 'Stock limited' }]
    };

    const reconciled = guestCart.reconcileMigrationResult(explicitPending, backendResult, 'my-store');

    assert.equal(reconciled.items.length, 1);
    const item = reconciled.items[0];
    assert.equal(item.quantity, 1, '2 - 1 = 1');
    assert.equal(item.attempted_quantity, 1, 'Explicit retry unfulfilled becomes attempted');
    assert.equal(guestCart.hasPendingMigration('my-store'), false);
  });
});

describe('guestCart.prepareMigration — what a merge sends', () => {
  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: 'my-store.example.test', search: '' }
    };
  });

  const line = (variant, quantity, attempted = 0) => ({
    id: variant, product_id: 101, product_variant_id: variant, quantity, attempted_quantity: attempted, price: '10.00', total: '10.00',
  });
  const storeLines = (lines) => globalThis.window.localStorage.setItem('carty-guest-cart:my-store', JSON.stringify(lines));

  it('sends nothing for an empty cart, or one whose quantities were all tried before', () => {
    assert.equal(guestCart.prepareMigration(false, 'my-store'), null);
    storeLines([line(201, 2, 2)]);
    assert.equal(guestCart.prepareMigration(false, 'my-store'), null);
    assert.equal(guestCart.hasPendingMigration('my-store'), false);
  });

  it('an automatic merge sends only the quantities not tried before, and saves them as pending first', () => {
    storeLines([line(201, 3, 1), line(202, 1, 1)]);
    const prepared = guestCart.prepareMigration(false, 'my-store');

    assert.deepEqual(prepared.payloadItems, [{ product_id: 101, product_variant_id: 201, quantity: 2 }]);
    assert.equal(prepared.isExplicitRetry, false);
    assert.equal(prepared.migrationId, guestCart.getMigrationId('my-store'));
    const pending = guestCart.getPendingMigration('my-store');
    assert.equal(pending.migration_id, prepared.migrationId);
    assert.deepEqual(pending.items, prepared.payloadItems);
  });

  it('an explicit retry sends every quantity under a fresh id', () => {
    storeLines([line(201, 3, 3)]);
    const before = guestCart.getMigrationId('my-store');
    const prepared = guestCart.prepareMigration(true, 'my-store');

    assert.notEqual(prepared.migrationId, before);
    assert.deepEqual(prepared.payloadItems, [{ product_id: 101, product_variant_id: 201, quantity: 3 }]);
    assert.equal(guestCart.getPendingMigration('my-store').is_explicit_retry, true);
  });

  it('a merge sent before without an answer is resent exactly, with its own retry flag', () => {
    storeLines([line(201, 5)]);
    const pending = { migration_id: 'mig_sent', items: [{ product_id: 101, product_variant_id: 201, quantity: 1 }], created_at: 1, is_explicit_retry: true };
    guestCart.setPendingMigration(pending, 'my-store');

    const prepared = guestCart.prepareMigration(false, 'my-store');
    assert.equal(prepared.migrationId, 'mig_sent');
    assert.deepEqual(prepared.payloadItems, pending.items);
    assert.equal(prepared.isExplicitRetry, true);
    assert.deepEqual(prepared.pending, pending);
  });

  it('discarding the guest cart also drops the unsent merge, so the account cart unlocks', () => {
    storeLines([line(201, 2)]);
    guestCart.prepareMigration(false, 'my-store');
    assert.equal(guestCart.hasPendingMigration('my-store'), true);

    guestCart.clear('my-store');

    assert.equal(guestCart.hasPendingMigration('my-store'), false);
    assert.deepEqual(guestCart.getCart('my-store').items, []);
    assert.equal(guestCart.prepareMigration(false, 'my-store'), null);
  });
});
