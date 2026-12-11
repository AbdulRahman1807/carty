import { useState } from 'react';
import { AlertCircle, AlertTriangle, Check, CheckCircle2, Clock, Copy, CreditCard, RefreshCw } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Badge from '../ui/Badge';
import Button from '../ui/Button';
import { formatPrice, type ConfirmationState, type OrderDetail } from '../../lib/orderConfirmation';

const getStatusBadge = (status: string) => {
  switch (status?.toLowerCase()) {
    case 'confirmed':
      return <Badge variant="success" withDot>Confirmed</Badge>;
    case 'processing':
      return <Badge variant="primary" withDot>Processing</Badge>;
    case 'shipped':
      return <Badge variant="secondary" withDot>Shipped</Badge>;
    case 'delivered':
      return <Badge variant="success" withDot>Delivered</Badge>;
    case 'cancelled':
      return <Badge variant="error" withDot>Cancelled</Badge>;
    case 'payment_requires_review':
      return <Badge variant="warning" withDot>Payment Review</Badge>;
    case 'pending':
    default:
      return <Badge variant="warning" withDot>Pending</Badge>;
  }
};

const getPaymentStatusBadge = (paymentStatus: string) => {
  switch (paymentStatus?.toLowerCase()) {
    case 'paid':
      return <Badge variant="success" withDot>Paid</Badge>;
    case 'refunded':
      return <Badge variant="neutral" withDot>Refunded</Badge>;
    case 'partially_refunded':
      return <Badge variant="warning" withDot>Partially Refunded</Badge>;
    case 'unpaid':
    default:
      return <Badge variant="error" withDot>Unpaid</Badge>;
  }
};

interface Props {
  order: OrderDetail;
  state: ConfirmationState;
  retryingPayment: boolean;
  onCompletePayment: () => void;
  onCheckForUpdates: () => void;
  /** While a payment is being confirmed: the page stopped checking by itself. */
  gaveUpWaiting: boolean;
}

/** The top card: how the order stands, its number and status, and paying for it if it's unpaid. */
export default function ConfirmationHero({ order, state, retryingPayment, onCompletePayment, onCheckForUpdates, gaveUpWaiting }: Props) {
  const { isPaid, isCancelled, awaitingCashOnDelivery, isUnpaid, isConfirmingPayment, isRequiresReview, holdUntil, isExpired } = state;
  const [copied, setCopied] = useState(false);

  const copyOrderNumber = () => {
    if (!order?.order_number) return;
    navigator.clipboard.writeText(order.order_number);
    setCopied(true);
    toast.success('Order number copied to clipboard');
    setTimeout(() => setCopied(false), 2000);
  };

  return (
    <div className="bg-white rounded-3xl p-6 sm:p-10 border border-neutral-200/80 shadow-sm text-center relative overflow-hidden">
      {/* Subtle background decoration */}
      <div className="absolute -top-20 -right-20 w-60 h-60 bg-primary-100/40 rounded-full blur-3xl pointer-events-none" />
      <div className="absolute -bottom-20 -left-20 w-60 h-60 bg-emerald-100/40 rounded-full blur-3xl pointer-events-none" />

      {/* Icon Badge */}
      <div className="inline-flex items-center justify-center mb-4">
        {isPaid || awaitingCashOnDelivery ? (
          <div className="w-16 h-16 sm:w-20 sm:h-20 bg-emerald-50 text-emerald-600 rounded-3xl flex items-center justify-center ring-8 ring-emerald-50/60 shadow-sm animate-in zoom-in-90 duration-300">
            <CheckCircle2 className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
          </div>
        ) : isCancelled ? (
          <div className="w-16 h-16 sm:w-20 sm:h-20 bg-rose-50 text-rose-600 rounded-3xl flex items-center justify-center ring-8 ring-rose-50/60 shadow-sm">
            <AlertCircle className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
          </div>
        ) : isRequiresReview ? (
          <div className="w-16 h-16 sm:w-20 sm:h-20 bg-amber-50 text-amber-600 rounded-3xl flex items-center justify-center ring-8 ring-amber-50/60 shadow-sm">
            <AlertTriangle className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
          </div>
        ) : (
          <div className="w-16 h-16 sm:w-20 sm:h-20 bg-amber-50 text-amber-600 rounded-3xl flex items-center justify-center ring-8 ring-amber-50/60 shadow-sm">
            <Clock className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
          </div>
        )}
      </div>

      <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 font-['Outfit'] tracking-tight mb-2">
        {isPaid || awaitingCashOnDelivery
          ? 'Thank You! Order Confirmed'
          : isCancelled
          ? 'Order Cancelled'
          : isRequiresReview
          ? 'Payment Under Review'
          : isConfirmingPayment
          ? 'Confirming Your Payment'
          : 'Awaiting Payment'}
      </h1>

      <p className="text-sm sm:text-base text-neutral-600 max-w-lg mx-auto mb-6">
        {awaitingCashOnDelivery
          ? `We are preparing your shipment. Please keep ${formatPrice(order.amount_due_on_delivery ?? order.total)} ready to pay the courier in cash when it arrives.`
          : isPaid
          ? 'Your payment was successfully received and verified. We are preparing your shipment.'
          : isCancelled
          ? 'This order has been cancelled and inventory released.'
          : isRequiresReview
          ? 'Your payment has been recorded and is currently being verified by our operations team.'
          : isConfirmingPayment
          ? "We're waiting for your bank to confirm your payment. This page updates by itself. Please don't pay again."
          : `Your order isn't placed until it's paid.${holdUntil ? ` We're holding your items until ${holdUntil}; after that the order is cancelled.` : ''}`}
      </p>

      {/* Order Reference Pill */}
      <div className="inline-flex flex-wrap items-center justify-center gap-2 sm:gap-3 bg-neutral-100/80 px-4 py-2.5 rounded-2xl border border-neutral-200">
        <span className="text-xs font-semibold text-neutral-500 uppercase tracking-wider">Order Reference:</span>
        <span className="font-mono font-bold text-sm sm:text-base text-neutral-900">{order.order_number}</span>
        <button
          type="button"
          onClick={copyOrderNumber}
          title="Copy Order Number"
          className="p-1 hover:bg-white rounded-lg text-neutral-500 hover:text-neutral-800 transition-colors"
        >
          {copied ? <Check className="w-4 h-4 text-emerald-600" /> : <Copy className="w-4 h-4" />}
        </button>
      </div>
      {order.invoice_number && (
        <p className="mt-2 text-xs text-neutral-500">
          Tax invoice: <span className="font-mono font-semibold text-neutral-700">{order.invoice_number}</span>
        </p>
      )}

      {/* Badges Row */}
      <div className="flex flex-wrap items-center justify-center gap-2 mt-4">
        <div className="flex items-center gap-1.5 text-xs text-neutral-500">
          <span>Fulfillment:</span>
          {getStatusBadge(order.status)}
        </div>
        <div className="w-1 h-1 rounded-full bg-neutral-300 hidden sm:block" />
        <div className="flex items-center gap-1.5 text-xs text-neutral-500">
          <span>Payment:</span>
          {awaitingCashOnDelivery
            ? <Badge variant="secondary" withDot>Cash on delivery</Badge>
            : isConfirmingPayment
            ? <Badge variant="warning" withDot>Confirming</Badge>
            : getPaymentStatusBadge(order.payment_status)}
        </div>
        <div className="w-1 h-1 rounded-full bg-neutral-300 hidden sm:block" />
        <div className="text-xs text-neutral-500">
          {new Date(order.created_at).toLocaleDateString('en-IN', {
            day: 'numeric',
            month: 'short',
            year: 'numeric',
            hour: '2-digit',
            minute: '2-digit',
          })}
        </div>
      </div>

      {/* Action Row for Unpaid / Actionable Order. A payment being confirmed is never offered again. */}
      {isConfirmingPayment ? (
        gaveUpWaiting && (
          <div className="mt-6 pt-6 border-t border-neutral-100 flex flex-col items-center justify-center gap-3 text-center">
            <p className="text-xs text-neutral-500 max-w-md">
              Your bank hasn't confirmed it yet. You don't need to pay again: check back in a few minutes, or contact the store if this doesn't change.
            </p>
            <Button variant="outline" size="md" onClick={onCheckForUpdates} leftIcon={<RefreshCw className="w-4 h-4" />}>
              Check again
            </Button>
          </div>
        )
      ) : isUnpaid && isExpired ? (
        <div className="mt-6 pt-6 border-t border-neutral-100 flex flex-col items-center justify-center text-center">
          <span className="inline-flex items-center text-xs font-semibold text-amber-700 bg-amber-50 border border-amber-200 px-3 py-1.5 rounded-xl">
            Order reservation has expired and inventory has been released.
          </span>
        </div>
      ) : isUnpaid && !isCancelled ? (
        <div className="mt-6 pt-6 border-t border-neutral-100 flex flex-wrap items-center justify-center gap-3">
          <Button
            variant="primary"
            size="md"
            onClick={onCompletePayment}
            disabled={retryingPayment}
            leftIcon={<CreditCard className="w-4 h-4" />}
          >
            {retryingPayment ? 'Launching Payment Gateway…' : 'Complete Payment Now'}
          </Button>
          <Button
            variant="outline"
            size="md"
            onClick={onCheckForUpdates}
            leftIcon={<RefreshCw className="w-4 h-4" />}
          >
            Check for Updates
          </Button>
        </div>
      ) : null}
    </div>
  );
}
