// The order confirmation page's rules that need no screen (src/lib/orderConfirmation.ts): what it
// says about where the order stands, and when its items leave the cart.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { confirmationState, paidOrderNumber } = await import('../src/lib/orderConfirmation.ts');

const NOW = new Date('2026-12-10T10:00:00Z');
const order = (overrides = {}) => ({
  id: 1, order_number: 'ORD-1', status: 'pending', payment_status: 'unpaid', payment_method: 'online',
  subtotal: '100', discount: '0', tax: '0', shipping_fee: '0', total: '100', created_at: NOW.toISOString(), order_items: [],
  ...overrides,
});

describe('confirmationState', () => {
  it('an unpaid online order is waiting for payment and holds its items until it expires', () => {
    const state = confirmationState(order({ expires_at: '2026-12-10T10:30:00Z' }), NOW);
    assert.equal(state.isUnpaid, true);
    assert.equal(state.isExpired, false);
    assert.ok(state.holdUntil);
    assert.equal(confirmationState(order({ expires_at: '2026-12-10T09:30:00Z' }), NOW).isExpired, true);
    assert.equal(confirmationState(order({ is_expired: true }), NOW).isExpired, true);
  });

  it('an unpaid cash-on-delivery order is confirmed and waits for the courier, not for a payment', () => {
    const state = confirmationState(order({ payment_method: 'cash_on_delivery', status: 'confirmed' }), NOW);
    assert.equal(state.awaitingCashOnDelivery, true);
    assert.equal(state.isUnpaid, false);
    assert.equal(state.holdUntil, null);
    assert.equal(confirmationState(order({ payment_method: 'cash_on_delivery', status: 'cancelled' }), NOW).awaitingCashOnDelivery, false);
  });

  it('a payment the bank is still confirming is shown as being confirmed, not as unpaid', () => {
    // The server says so (on any device), or this tab was just told by the payment check.
    assert.equal(confirmationState(order({ payment_awaiting_capture: true }), NOW).isConfirmingPayment, true);
    assert.equal(confirmationState(order(), NOW, { paymentPending: true }).isConfirmingPayment, true);
    assert.equal(confirmationState(order(), NOW).isConfirmingPayment, false);
    // Once the order is paid or cancelled, that is what it shows.
    assert.equal(confirmationState(order({ payment_status: 'paid', status: 'confirmed' }), NOW, { paymentPending: true }).isConfirmingPayment, false);
    assert.equal(confirmationState(order({ status: 'cancelled', payment_awaiting_capture: true }), NOW).isConfirmingPayment, false);
  });

  it('reads paid, cancelled and payment review from the order', () => {
    assert.equal(confirmationState(order({ payment_status: 'paid' }), NOW).isPaid, true);
    assert.equal(confirmationState(order({ status: 'cancelled' }), NOW).isCancelled, true);
    assert.equal(confirmationState(order({ status: 'payment_requires_review' }), NOW).isRequiresReview, true);
  });
});

describe('paidOrderNumber', () => {
  it('is the order number once the order is paid, or placed by cash on delivery and not cancelled', () => {
    assert.equal(paidOrderNumber(order({ payment_status: 'paid' })), 'ORD-1');
    assert.equal(paidOrderNumber(order({ payment_method: 'cash_on_delivery' })), 'ORD-1');
    assert.equal(paidOrderNumber(order({ payment_method: 'cash_on_delivery', status: 'cancelled' })), null);
    assert.equal(paidOrderNumber(order()), null);
    assert.equal(paidOrderNumber(null), null);
  });
});
