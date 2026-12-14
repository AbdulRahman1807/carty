import { Link } from 'react-router';
import { ArrowRight, ShoppingBag } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import type { CartSummary } from '../../services/cartService';
import { formatMoney, toPaise } from '../../lib/money';
import { includedGstNote } from '../../utils/tax';

interface Props {
  summary: CartSummary | null;
  itemCount: number;
  hasUnavailableItems: boolean;
  hasPriceChanges: boolean;
  /** The totals couldn't be fetched (a guest cart is priced on request). */
  pricingFailed: boolean;
  onRetryPricing: () => void;
}

/** The server's totals for the cart (estimates until checkout knows the address) and the way to checkout. */
export default function CartSummaryPanel({ summary, itemCount, hasUnavailableItems, hasPriceChanges, pricingFailed, onRetryPricing }: Props) {
  // Shown where an amount will be: still on its way, or not available.
  const pending = pricingFailed ? '—' : '…';

  return (
    <div className="bg-white border border-neutral-100 rounded-3xl p-6 sm:p-8 shadow-xl shadow-neutral-200/40 sticky top-28 mb-10 lg:mb-0">

      <h3 className="font-display font-bold text-xl text-neutral-900 mb-6">Order Summary</h3>

      {pricingFailed && (
        <div role="alert" className="mb-4 rounded-xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm text-rose-700">
          Your cart’s total couldn’t be loaded.{' '}
          <button type="button" onClick={onRetryPricing} className="font-bold underline">
            Try again
          </button>
        </div>
      )}

      <div className="space-y-4 mb-6 text-sm font-medium text-neutral-600">
        <div className="flex justify-between items-center">
          <span>Subtotal ({itemCount} items)</span>
          <span className="text-neutral-900 font-bold">{summary ? formatMoney(summary.subtotal) : pending}</span>
        </div>
        <div className="flex justify-between items-center">
          <span>Shipping (estimate)</span>
          {summary && toPaise(summary.shipping_fee) === 0 ? (
            <span className="font-bold text-emerald-600 bg-emerald-50 px-2 py-0.5 rounded-md">FREE</span>
          ) : (
            <span className="font-bold text-neutral-900">{summary ? formatMoney(summary.shipping_fee) : pending}</span>
          )}
        </div>
        {summary && !summary.tax_inclusive && (
          <div className="flex justify-between items-center">
            <span>GST (estimate)</span>
            <span className="text-neutral-900 font-bold">{formatMoney(summary.tax, { showPaise: true })}</span>
          </div>
        )}
      </div>

      <div className="flex justify-between items-end font-display font-bold text-neutral-900 border-t border-neutral-100 pt-6">
        <span className="text-lg">Total</span>
        <span className="text-3xl text-primary-600 tracking-tight">{summary ? formatMoney(summary.total) : pending}</span>
      </div>

      <p className="text-xs text-neutral-500 text-right mt-2 font-medium">
        {summary?.tax_inclusive && toPaise(summary.tax) > 0 ? `${includedGstNote(summary.tax)}. ` : ''}
        Shipping is confirmed at checkout.
      </p>

      {hasUnavailableItems ? (
        <div className="mt-8 space-y-2">
          <button
            type="button"
            disabled
            className="w-full py-4 px-6 bg-neutral-200 text-neutral-400 font-bold rounded-2xl flex items-center justify-center gap-2 cursor-not-allowed"
          >
            Proceed to Checkout
            <ArrowRight className="w-5 h-5 ml-1" />
          </button>
          <p className="text-xs text-rose-600 font-medium text-center">
            Please remove unavailable items from your cart before checkout
          </p>
        </div>
      ) : hasPriceChanges ? (
        <div className="mt-8 space-y-2">
          <button
            type="button"
            disabled
            className="w-full py-4 px-6 bg-neutral-200 text-neutral-400 font-bold rounded-2xl flex items-center justify-center gap-2 cursor-not-allowed"
          >
            Proceed to Checkout
            <ArrowRight className="w-5 h-5 ml-1" />
          </button>
          <p className="text-xs text-amber-700 font-medium text-center">
            Please accept the updated item prices above to proceed to checkout
          </p>
        </div>
      ) : (
        <Link to={ROUTES.CHECKOUT} className="flex mt-8 w-full py-4 px-6 bg-linear-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white font-bold rounded-2xl items-center justify-center gap-2 shadow-lg shadow-primary-500/25 transition-all duration-300 hover:-translate-y-0.5 active:scale-95">
          Proceed to Checkout
          <ArrowRight className="w-5 h-5 ml-1" />
        </Link>
      )}

      <div className="mt-6 flex items-center justify-center gap-2 text-xs font-bold text-neutral-400 bg-neutral-50 py-3 rounded-xl border border-neutral-100">
        <ShoppingBag className="w-4 h-4" /> Secure checkout
      </div>
    </div>
  );
}
