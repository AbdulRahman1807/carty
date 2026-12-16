// The admin order view's rules that need no screen (src/lib/adminOrder.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { amountDueOnDelivery, paidInCash, refundOperationsOf, hasDiscrepancy, canMarkFailed, refundNotAllowed, refundableOf, refundablePayments } = await import('../src/lib/adminOrder.ts');

describe('admin order rules', () => {
  it('lists each refund once, from the order and from its payments', () => {
    const order = { refund_operations: [{ id: 1 }], payments: [{ refund_operations: [{ id: 1 }, { id: 2 }] }, {}] };
    assert.deepEqual(refundOperationsOf(order).map((r) => r.id), [1, 2]);
    assert.deepEqual(refundOperationsOf(null), []);
  });

  it('flags a payment review, or a flagged payment or refund', () => {
    assert.equal(hasDiscrepancy({ status: 'confirmed', payments: [] }, []), false);
    assert.equal(hasDiscrepancy({ status: 'payment_requires_review' }, []), true);
    assert.equal(hasDiscrepancy({ status: 'confirmed', payments: [{ requires_manual_review: true }] }, []), true);
    assert.equal(hasDiscrepancy({ status: 'confirmed' }, [{ financial_discrepancy: true }]), true);
  });

  it('knows what the courier collects and whether the order was paid in cash', () => {
    assert.equal(amountDueOnDelivery({ amount_due_on_delivery: '499.00' }), '499.00');
    assert.equal(amountDueOnDelivery({ amount_due_on_delivery: '0.00' }), null);
    assert.equal(paidInCash({ payments: [{ provider: 'cash_on_delivery', status: 'completed' }] }), true);
    assert.equal(paidInCash({ payments: [{ provider: 'cash_on_delivery', status: 'pending' }] }), false);
    assert.equal(paidInCash({ payments: [{ provider: 'razorpay', status: 'completed' }] }), false);
  });

  it('offers Mark failed only on a refund Razorpay never confirmed', () => {
    assert.equal(canMarkFailed({ status: 'reconciliation_needed' }), true);
    assert.equal(canMarkFailed({ status: 'rate_limited' }), true);
    assert.equal(canMarkFailed({ status: 'reconciliation_needed', gateway_refund_id: 'rfnd_1' }), false);
    assert.equal(canMarkFailed({ status: 'submitted' }), false);
    assert.equal(canMarkFailed({ status: 'processed' }), false);
  });

  it('a returned item\'s refund is rupees with at most two decimals, and only the owner may refund more than the items\' value', () => {
    assert.equal(refundNotAllowed('500.00', '500.00', false), false);
    assert.equal(refundNotAllowed('0', '500.00', false), false, 'nothing refunded');
    assert.equal(refundNotAllowed('500.01', '500.00', false), true);
    assert.equal(refundNotAllowed('600', '500.00', true), false, 'the owner can add shipping or goodwill');
    for (const typed of ['', '-1', '12.345', '1e3', 'abc', '5,00']) {
      assert.equal(refundNotAllowed(typed, '500.00', true), true, typed);
    }
  });

  it('offers a refund on a payment that was received and still has money in it', () => {
    const paid = { id: 1, status: 'completed', amount: '1000.00', total_refunded_amount: '0.00' };
    const part = { id: 2, status: 'partially_refunded', amount: '500.00', total_refunded_amount: '120.50' };
    const all = { id: 3, status: 'partially_refunded', amount: '500.00', total_refunded_amount: '500.00' };
    const waiting = { id: 4, status: 'pending', amount: '500.00', total_refunded_amount: '0.00' };
    assert.equal(refundableOf(part), 37950);
    assert.equal(refundableOf(all), 0);
    assert.deepEqual(refundablePayments({ payments: [paid, part, all, waiting] }).map((p) => p.id), [1, 2]);
    assert.deepEqual(refundablePayments(null), []);
  });
});
