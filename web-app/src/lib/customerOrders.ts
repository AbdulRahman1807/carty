import type { Order } from '../api/order';
import type { ReorderResult } from '../services/cartService';
import { formatMoney, type Money } from './money';

// What the customer's account page decides about an order, with no screen in it: how its status
// reads, what can still be done with it, and what "Buy again" tells the customer.

const STATUS_CLASSES: Record<string, string> = {
  pending: 'bg-amber-50 text-amber-700 border-amber-200',
  processing: 'bg-primary-50 text-primary-700 border-primary-200',
  shipped: 'bg-blue-50 text-blue-700 border-blue-200',
  delivered: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  cancelled: 'bg-red-50 text-red-700 border-red-200',
  return_requested: 'bg-amber-50 text-amber-700 border-amber-200',
  return_approved: 'bg-blue-50 text-blue-700 border-blue-200',
  returned: 'bg-neutral-50 text-neutral-600 border-neutral-200',
};
const OTHER_STATUS_CLASS = 'bg-neutral-50 text-neutral-600 border-neutral-200';

/** The colours of an order's status badge; a status with none of its own gets the neutral ones. */
export const orderStatusClass = (status: string): string => STATUS_CLASSES[(status || '').toLowerCase()] ?? OTHER_STATUS_CLASS;

/** Order statuses as customers read them ("return_requested" → "Return requested"). */
export const orderStatusLabel = (status: string): string => {
  const text = (status || '').replace(/_/g, ' ');
  return text.charAt(0).toUpperCase() + text.slice(1);
};

/** " +2 more items" after the first item's name, for an order of `itemCount` items; nothing for one item. */
export const moreItemsLabel = (itemCount: number | undefined): string => {
  if (!itemCount || itemCount <= 1) return '';
  const more = itemCount - 1;
  return ` +${more} more item${more > 1 ? 's' : ''}`;
};

/** An unpaid online order is held for the customer until it expires, as the API says or by its date. */
export const isOrderExpired = (order: { is_expired?: boolean; expires_at?: string | null }, now: Date = new Date()): boolean =>
  Boolean(order.is_expired || (order.expires_at && new Date(order.expires_at) <= now));

/**
 * What an unpaid order offers for its payment: to pay now, a note that the time is up, a note
 * that the bank is still confirming a payment (never a second one), or nothing.
 */
export const paymentAction = (
  order: Pick<Order, 'status' | 'payment_status' | 'is_expired' | 'expires_at' | 'payment_awaiting_capture'>,
  now: Date = new Date(),
): 'pay' | 'expired' | 'confirming' | null => {
  if (order.status !== 'pending' || order.payment_status !== 'unpaid') return null;
  if (order.payment_awaiting_capture) return 'confirming';
  return isOrderExpired(order, now) ? 'expired' : 'pay';
};

/**
 * A pending order that is still held, or a confirmed order that hasn't shipped, can be cancelled
 * (Refund Policy, Terms); a paid one is refunded automatically. An order under payment review
 * is the store's to settle.
 */
export const canCancelOrder = (order: { status: string; is_expired?: boolean; expires_at?: string | null }, now: Date = new Date()): boolean =>
  (order.status === 'pending' && !isOrderExpired(order, now)) || ['confirmed', 'processing'].includes(order.status);

/** The question asked before cancelling: a paid order says where its refund goes. */
export const cancelQuestion = (order: { payment_status?: string; payment_method?: string; total?: Money }): string => {
  const refund = order.payment_status === 'paid' && order.payment_method !== 'cash_on_delivery'
    ? ` The ${formatMoney(order.total)} you paid will be refunded to your original payment method, usually within 5–7 business days.`
    : '';
  return `Are you sure you want to cancel this order?${refund} This can't be undone.`;
};

/** Only a delivered order can be bought again. */
export const canBuyAgain = (order: Pick<Order, 'status'>): boolean => order.status === 'delivered';

/** The day a delivered order stopped being returnable, once that day has passed; otherwise null. */
export const returnsClosedOn = (order: Pick<Order, 'status' | 'return_options'>, now: Date = new Date()): string | null => {
  const { return_options: options } = order;
  if (order.status !== 'delivered' || options?.eligible || !options?.deadline) return null;
  return new Date(options.deadline) < now ? options.deadline : null;
};

export type ReorderOutcome = {
  level: 'error' | 'warning' | 'success';
  message: string;
  /** Whether something went into the cart (and so the customer is taken to it). */
  addedAny: boolean;
};

/** What to tell the customer after "Buy again", and whether to take them to the cart. */
export const reorderOutcome = (result: Partial<Pick<ReorderResult, 'added' | 'skipped'>> | undefined): ReorderOutcome => {
  const { added = [], skipped = [] } = result ?? {};
  if (added.length === 0) {
    const message = skipped.length
      ? `Nothing could be added: ${skipped.map((line) => `${line.product_name} (${line.reason})`).join('; ')}`
      : 'Nothing could be added.';
    return { level: 'error', message, addedAny: false };
  }
  if (skipped.length) {
    const left = skipped.map((line) => `${line.product_name}${line.variant_name ? ` (${line.variant_name})` : ''}: ${line.reason}`).join('; ');
    return { level: 'warning', message: `Added what we could. ${left}`, addedAny: true };
  }
  return { level: 'success', message: 'Added to your cart', addedAny: true };
};
