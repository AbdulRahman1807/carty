import type { Order, RefundOperation } from '../api/order';
import { toPaise, type Money } from './money';

// The admin order view's rules (components/orders/OrderDetailsModal).

/** What the courier still has to collect for a cash-on-delivery order, or null when nothing. */
export function amountDueOnDelivery(order: Order | null | undefined): Money | null {
  return toPaise(order?.amount_due_on_delivery) > 0 ? order?.amount_due_on_delivery ?? null : null;
}

/** Collected in cash, so returns are refunded by the team itself (not through Razorpay). */
export function paidInCash(order: Order | null | undefined): boolean {
  return Boolean(order?.payments?.some((p) => p.provider === "cash_on_delivery" && p.status !== "pending"));
}

/** The order's refunds, from the order and from each payment, each once. */
export function refundOperationsOf(order: Order | null | undefined): RefundOperation[] {
  return [
    ...(order?.refund_operations || []),
    ...(order?.payments?.flatMap((p) => p.refund_operations || []) || []),
  ].filter((op, idx, arr) => arr.findIndex((x) => x.id === op.id) === idx);
}

/** A payment review, or a payment or refund flagged for a discrepancy or manual review. */
export function hasDiscrepancy(order: Order | null | undefined, refundOperations: RefundOperation[]): boolean {
  return Boolean(
    order?.status === "payment_requires_review" ||
    order?.payments?.some((p) => p.financial_discrepancy || p.requires_manual_review) ||
    refundOperations.some((r) => r.financial_discrepancy || r.requires_manual_review)
  );
}

/** A refund Razorpay never confirmed, which the owner may mark failed after checking the Razorpay dashboard. */
export function canMarkFailed(refund: RefundOperation): boolean {
  return !refund.gateway_refund_id && (refund.status === "rate_limited" || refund.status === "reconciliation_needed");
}

// The refund field accepts rupees with at most two decimals.
const REFUND_INPUT = /^\d+(\.\d{1,2})?$/;

/**
 * Whether a returned item's refund can't be sent as typed: it isn't rupees with at most two
 * decimals, or a team member who isn't the owner asks for more than the returned items' value
 * (the owner may add shipping or goodwill).
 */
export function refundNotAllowed(typed: string, itemsValue: Money, isOwner: boolean): boolean {
  const refund = typed.trim();
  if (!REFUND_INPUT.test(refund)) return true;
  return !isOwner && toPaise(refund) > toPaise(itemsValue);
}
