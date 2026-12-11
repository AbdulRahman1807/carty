// The account page's rules that need no screen: which tab is open (src/lib/account.ts) and what
// the customer's orders offer and say (src/lib/customerOrders.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { ACCOUNT_TABS, tabFromSearchParams, profileNameError } = await import('../src/lib/account.ts');
const {
  orderStatusClass, orderStatusLabel, moreItemsLabel, isOrderExpired, paymentAction, canCancelOrder, cancelQuestion, canBuyAgain,
  returnsClosedOn, reorderOutcome,
} = await import('../src/lib/customerOrders.ts');

const NOW = new Date('2025-06-01T12:00:00Z');
const PAST = '2025-05-01T00:00:00Z';
const LATER = '2025-07-01T00:00:00Z';

describe('The account tabs', () => {
  it('are the profile, orders, wishlist and addresses', () => {
    assert.deepEqual([...ACCOUNT_TABS], ['profile', 'orders', 'wishlist', 'addresses']);
  });

  it('are named in the address, and anything else is the profile', () => {
    const tab = (query) => tabFromSearchParams(new URLSearchParams(query));
    for (const name of ACCOUNT_TABS) assert.equal(tab(`tab=${name}`), name);
    assert.equal(tab(''), 'profile');
    assert.equal(tab('tab='), 'profile');
    assert.equal(tab('tab=bogus'), 'profile');
    assert.equal(tab('tab=Orders'), 'profile');
    // Names every object has are not tabs.
    for (const name of ['toString', 'constructor', '__proto__']) assert.equal(tab(`tab=${name}`), 'profile');
    assert.equal(tab('x=1&tab=wishlist'), 'wishlist');
  });
});

describe('The profile form', () => {
  it('needs a name that is more than spaces', () => {
    assert.equal(profileNameError(''), 'Name is required');
    assert.equal(profileNameError('   '), 'Name is required');
    assert.equal(profileNameError(' Asha '), undefined);
  });
});

describe('How an order reads', () => {
  it('turns a status into words', () => {
    assert.equal(orderStatusLabel('return_requested'), 'Return requested');
    assert.equal(orderStatusLabel('payment_requires_review'), 'Payment requires review');
    assert.equal(orderStatusLabel('pending'), 'Pending');
    assert.equal(orderStatusLabel(''), '');
    assert.equal(orderStatusLabel(undefined), '');
  });

  it('colours the statuses it knows and leaves others neutral', () => {
    assert.match(orderStatusClass('delivered'), /emerald/);
    assert.match(orderStatusClass('cancelled'), /red/);
    assert.match(orderStatusClass('PENDING'), /amber/);
    for (const status of ['confirmed', 'return_rejected', 'payment_requires_review', '', undefined, 'toString']) {
      assert.equal(orderStatusClass(status), 'bg-neutral-50 text-neutral-600 border-neutral-200', String(status));
    }
  });

  it('counts the items after the first', () => {
    assert.equal(moreItemsLabel(undefined), '');
    assert.equal(moreItemsLabel(0), '');
    assert.equal(moreItemsLabel(1), '');
    assert.equal(moreItemsLabel(2), ' +1 more item');
    assert.equal(moreItemsLabel(3), ' +2 more items');
  });
});

describe('What an order offers', () => {
  const unpaid = (overrides = {}) => ({ status: 'pending', payment_status: 'unpaid', ...overrides });

  it('holds an unpaid online order until the API says it expired or its date has passed', () => {
    assert.equal(isOrderExpired({}, NOW), false);
    assert.equal(isOrderExpired({ expires_at: LATER }, NOW), false);
    assert.equal(isOrderExpired({ expires_at: PAST }, NOW), true);
    assert.equal(isOrderExpired({ expires_at: NOW.toISOString() }, NOW), true, 'at the moment it ends');
    assert.equal(isOrderExpired({ is_expired: true, expires_at: LATER }, NOW), true);
    assert.equal(isOrderExpired({ is_expired: false }, NOW), false);
  });

  it('offers payment only for a pending unpaid order, until it expires', () => {
    assert.equal(paymentAction(unpaid({ expires_at: LATER }), NOW), 'pay');
    assert.equal(paymentAction(unpaid(), NOW), 'pay');
    assert.equal(paymentAction(unpaid({ is_expired: true }), NOW), 'expired');
    assert.equal(paymentAction(unpaid({ expires_at: PAST }), NOW), 'expired');
    assert.equal(paymentAction(unpaid({ payment_status: 'paid' }), NOW), null);
    assert.equal(paymentAction(unpaid({ status: 'confirmed' }), NOW), null);
    assert.equal(paymentAction(unpaid({ status: 'confirmed', is_expired: true }), NOW), null);
  });

  it('offers no second payment while the bank is still confirming one', () => {
    assert.equal(paymentAction(unpaid({ payment_awaiting_capture: true, expires_at: LATER }), NOW), 'confirming');
    assert.equal(paymentAction(unpaid({ payment_awaiting_capture: false, expires_at: LATER }), NOW), 'pay');
  });

  it('asks before cancelling, and says a paid order is refunded to how it was paid', () => {
    assert.match(cancelQuestion({ payment_status: 'paid', payment_method: 'online', total: '1050.0' }), /₹1,050 you paid will be refunded to your original payment method/);
    for (const order of [{ payment_status: 'unpaid', payment_method: 'online', total: '1050.0' }, { payment_status: 'unpaid', payment_method: 'cash_on_delivery', total: '1050.0' }]) {
      assert.doesNotMatch(cancelQuestion(order), /refund/, order.payment_method);
      assert.match(cancelQuestion(order), /can't be undone/);
    }
  });

  it('lets a held order be cancelled, and any confirmed order until it ships', () => {
    assert.equal(canCancelOrder(unpaid({ expires_at: LATER }), NOW), true);
    assert.equal(canCancelOrder(unpaid({ payment_status: 'paid' }), NOW), true, 'whatever its payment status');
    assert.equal(canCancelOrder(unpaid({ is_expired: true }), NOW), false);
    assert.equal(canCancelOrder(unpaid({ expires_at: PAST }), NOW), false);
    for (const status of ['confirmed', 'processing']) {
      assert.equal(canCancelOrder({ status, payment_method: 'cash_on_delivery' }, NOW), true, status);
      assert.equal(canCancelOrder({ status, payment_method: 'online' }, NOW), true, `online, ${status}`);
    }
    for (const status of ['shipped', 'delivered', 'cancelled', 'payment_requires_review']) {
      assert.equal(canCancelOrder({ status, payment_method: 'cash_on_delivery' }, NOW), false, status);
      assert.equal(canCancelOrder({ status, payment_method: 'online' }, NOW), false, `online, ${status}`);
    }
    assert.equal(canCancelOrder({ status: 'pending', payment_method: 'cash_on_delivery', is_expired: true }, NOW), false);
  });

  it('can be bought again once delivered', () => {
    assert.equal(canBuyAgain({ status: 'delivered' }), true);
    for (const status of ['pending', 'shipped', 'returned', 'cancelled']) assert.equal(canBuyAgain({ status }), false, status);
  });

  it('says when the returns closed, for a delivered order past its deadline', () => {
    const delivered = (return_options) => ({ status: 'delivered', return_options });
    assert.equal(returnsClosedOn(delivered({ eligible: false, deadline: PAST, items: [] }), NOW), PAST);
    assert.equal(returnsClosedOn(delivered({ eligible: false, deadline: LATER, items: [] }), NOW), null, 'still open, but nothing to return');
    assert.equal(returnsClosedOn(delivered({ eligible: true, deadline: PAST, items: [] }), NOW), null);
    assert.equal(returnsClosedOn(delivered({ eligible: false, deadline: null, items: [] }), NOW), null);
    assert.equal(returnsClosedOn(delivered(undefined), NOW), null);
    assert.equal(returnsClosedOn({ status: 'shipped', return_options: { eligible: false, deadline: PAST, items: [] } }, NOW), null);
  });
});

describe('What Buy again tells the customer', () => {
  const line = (overrides = {}) => ({ product_name: 'Linen Shirt', variant_name: 'M', quantity: 1, ...overrides });

  it('names what could not be added when nothing could', () => {
    assert.deepEqual(reorderOutcome({ added: [], skipped: [line({ reason: 'Out of stock' }), line({ product_name: 'Scarf', variant_name: null, reason: 'No longer sold' })] }), {
      level: 'error', message: 'Nothing could be added: Linen Shirt (Out of stock); Scarf (No longer sold)', addedAny: false,
    });
    assert.deepEqual(reorderOutcome({ added: [], skipped: [] }), { level: 'error', message: 'Nothing could be added.', addedAny: false });
    assert.deepEqual(reorderOutcome(undefined), { level: 'error', message: 'Nothing could be added.', addedAny: false });
    assert.deepEqual(reorderOutcome({}), { level: 'error', message: 'Nothing could be added.', addedAny: false });
  });

  it('warns about what was left out of an order that was added in part', () => {
    assert.deepEqual(reorderOutcome({ added: [line()], skipped: [line({ reason: 'Out of stock' }), line({ product_name: 'Scarf', variant_name: null, reason: 'No longer sold' })] }), {
      level: 'warning', message: 'Added what we could. Linen Shirt (M): Out of stock; Scarf: No longer sold', addedAny: true,
    });
  });

  it('confirms an order that went in whole', () => {
    assert.deepEqual(reorderOutcome({ added: [line()], skipped: [] }), { level: 'success', message: 'Added to your cart', addedAny: true });
  });
});
