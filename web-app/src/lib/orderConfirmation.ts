import type { OrderReturn, ReturnOptions } from '../api/returns';
import { formatMoney, type Money } from './money';
import type { ImageLike } from '../utils/images';

// The order confirmation page's order and the rules for what it says about it (pages/OrderConfirmation).

export interface OrderItem {
  id: number;
  product_id: number;
  product_variant_id?: number | null;
  product_name: string;
  price: string | number;
  quantity: number;
  total: string | number;
  product?: {
    id: number;
    /** The product's page address (/products/<slug>). */
    slug?: string;
    title: string;
    images?: ImageLike[];
    price?: number;
  };
}

export interface OrderShippingAddress {
  full_name?: string;
  email?: string;
  phone?: string;
  address?: string;
  city?: string;
  state?: string;
  zip_code?: string;
}

export interface OrderDetail {
  id: number;
  order_number: string;
  status: string;
  payment_status: string;
  payment_method?: 'online' | 'cash_on_delivery';
  /** What the courier collects at the door (zero unless an unpaid cash-on-delivery order). */
  amount_due_on_delivery?: Money;
  subtotal: number | string;
  discount: number | string;
  tax: number | string;
  shipping_fee: number | string;
  total: number | string;
  pricing_details?: unknown;
  invoice_number?: string | null;
  /** GST credit notes against the invoice (refunds, or an order returned undelivered). */
  credit_notes?: { id: number; credit_note_number: string; issued_at: string; amount: Money }[];
  coupon_code?: string;
  carrier_name?: string;
  tracking_number?: string;
  tracking_url?: string;
  shipped_at?: string;
  delivered_at?: string;
  cancelled_at?: string;
  cancellation_reason?: string;
  created_at: string;
  /** An unpaid online order's reservation ends at expires_at; is_expired once it has. */
  expires_at?: string | null;
  is_expired?: boolean;
  /** Paid at checkout, not yet confirmed by the bank: it mustn't be paid again. */
  payment_awaiting_capture?: boolean;
  shipping_address?: OrderShippingAddress;
  order_items: OrderItem[];
  /** Whether (and what) the customer can still return. */
  return_options?: ReturnOptions;
  order_returns?: OrderReturn[];
}

/** Where the order stands, as the page tells the customer. */
export interface ConfirmationState {
  isPaid: boolean;
  isCancelled: boolean;
  isCashOnDelivery: boolean;
  /** Confirmed and waiting for the courier to collect the total. */
  awaitingCashOnDelivery: boolean;
  /** An online order still waiting for its payment. */
  isUnpaid: boolean;
  /** Paid, and the bank hasn't confirmed it yet: the customer waits rather than paying again. */
  isConfirmingPayment: boolean;
  isRequiresReview: boolean;
  /** Until when an unpaid online order holds its items (it is cancelled after that). */
  holdUntil: string | null;
  /** An unpaid order's reservation has run out. */
  isExpired: boolean;
}

/**
 * `paymentPending`: this tab was just told the payment is being confirmed, or couldn't ask (the
 * server's payment_awaiting_capture says the same for any device once it knows).
 */
export function confirmationState(order: OrderDetail, now: Date = new Date(), { paymentPending = false } = {}): ConfirmationState {
  const isCancelled = order.status === 'cancelled';
  const isCashOnDelivery = order.payment_method === 'cash_on_delivery';
  const isUnpaid = order.payment_status === 'unpaid' && !isCashOnDelivery;
  return {
    isConfirmingPayment: isUnpaid && !isCancelled && Boolean(order.payment_awaiting_capture || paymentPending),
    isPaid: order.payment_status === 'paid',
    isCancelled,
    isCashOnDelivery,
    awaitingCashOnDelivery: isCashOnDelivery && order.payment_status === 'unpaid' && !isCancelled,
    isUnpaid,
    isRequiresReview: order.status === 'payment_requires_review',
    holdUntil: isUnpaid && order.expires_at
      ? new Date(order.expires_at).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' })
      : null,
    isExpired: Boolean(order.is_expired || (order.expires_at && new Date(order.expires_at) <= now)),
  };
}

/**
 * The order number whose items should leave the cart: a paid order, or a cash-on-delivery order
 * (confirmed when it is placed) that wasn't cancelled. Null otherwise.
 */
export function paidOrderNumber(order: OrderDetail | null): string | null {
  return order && (order.payment_status === 'paid' || (order.payment_method === 'cash_on_delivery' && order.status !== 'cancelled'))
    ? order.order_number
    : null;
}

/** An amount on the confirmation, to the paisa. */
export const formatPrice = (val: Money | undefined) => formatMoney(val, { showPaise: true });
