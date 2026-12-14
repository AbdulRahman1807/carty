import { AlertCircle, AlertTriangle, Check, Tag } from 'lucide-react';
import type { CartSummary } from '../../services/cartService';
import { formatMoney } from '../../lib/money';
import type { FreeShippingStatus } from '../../lib/cart';

/** A guest cart is still being merged into the account, or couldn't be. */
export function SyncNotice({ failed, onRetry, onDiscard }: { failed: boolean; onRetry: () => void; onDiscard: () => void }) {
  if (failed) {
    return (
      <div role="alert" className="bg-amber-50 border border-amber-200 rounded-3xl p-5 shadow-xs flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4">
        <p className="text-sm font-medium text-amber-900">
          The items you added before signing in couldn’t be added to your account’s cart.
        </p>
        <div className="flex gap-2 shrink-0">
          <button type="button" onClick={onRetry} className="px-4 py-2 bg-amber-700 hover:bg-amber-800 text-white font-bold text-xs rounded-xl">
            Try again
          </button>
          <button type="button" onClick={onDiscard} className="px-4 py-2 border border-amber-300 hover:bg-amber-100 text-amber-900 font-bold text-xs rounded-xl">
            Discard them
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="bg-blue-50 border border-blue-200 rounded-3xl p-4 shadow-xs text-blue-900 flex items-center gap-3">
      <div className="w-2.5 h-2.5 rounded-full bg-blue-500 animate-pulse shrink-0" />
      <p className="text-sm font-medium text-blue-800">
        A cart update is currently synchronizing with your account...
      </p>
    </div>
  );
}

/** Prices changed since the items were added; checkout waits until the shopper accepts them. */
export function PriceChangeNotice({ isAccepting, onAccept }: { isAccepting: boolean; onAccept: () => void }) {
  return (
    <div className="bg-amber-50 border border-amber-200 rounded-3xl p-5 shadow-xs text-amber-900 flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4">
      <div className="flex items-start gap-3.5">
        <div className="w-9 h-9 rounded-xl bg-amber-100 flex items-center justify-center shrink-0 text-amber-700">
          <AlertTriangle className="w-5 h-5" />
        </div>
        <div>
          <h4 className="font-bold text-amber-950 text-sm">Price Notice — Action Required</h4>
          <p className="text-xs text-amber-800 mt-1 leading-relaxed">
            Prices for items in your cart have changed since you added them. Please review the updated prices below and click Accept to proceed.
          </p>
        </div>
      </div>
      <button
        type="button"
        disabled={isAccepting}
        onClick={onAccept}
        className="px-4 py-2 bg-amber-600 hover:bg-amber-700 text-white font-bold text-xs rounded-xl transition-colors whitespace-nowrap shadow-xs self-end sm:self-center disabled:opacity-50"
      >
        {isAccepting ? 'Updating...' : 'I Accept Updated Prices'}
      </button>
    </div>
  );
}

/** Some lines can't be bought any more; checkout waits until they are removed. */
export function UnavailableNotice({ onRemove }: { onRemove: () => void }) {
  return (
    <div className="bg-rose-50 border border-rose-200 rounded-3xl p-5 shadow-xs text-rose-900 flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4">
      <div className="flex items-start gap-3.5">
        <div className="w-9 h-9 rounded-xl bg-rose-100 flex items-center justify-center shrink-0 text-rose-700">
          <AlertCircle className="w-5 h-5" />
        </div>
        <div>
          <h4 className="font-bold text-rose-950 text-sm">Unavailable Items in Cart</h4>
          <p className="text-xs text-rose-800 mt-1 leading-relaxed">
            Some items are no longer available for purchase. Please remove them before proceeding to checkout.
          </p>
        </div>
      </div>
      <button
        type="button"
        onClick={onRemove}
        className="px-4 py-2 bg-rose-600 hover:bg-rose-700 text-white font-bold text-xs rounded-xl transition-colors whitespace-nowrap shadow-xs self-end sm:self-center"
      >
        Remove Unavailable
      </button>
    </div>
  );
}

/** How far the cart is from free shipping, or that it has it. Nothing when the store offers none. */
export function FreeShippingBanner({ summary, status }: { summary: CartSummary | null; status: FreeShippingStatus }) {
  const { offersFreeShipping, qualifiesForFreeShipping, progress } = status;

  if (summary && offersFreeShipping && !qualifiesForFreeShipping) {
    return (
      <div className="bg-white border border-primary-100 rounded-3xl p-6 shadow-md shadow-primary-500/5 relative overflow-hidden">
        <div className="absolute top-0 left-0 w-1 h-full bg-primary-500" />
        <div className="flex justify-between items-center mb-3 text-sm font-bold text-neutral-800">
          <span className="flex items-center gap-2">
            <div className="w-6 h-6 rounded-full bg-primary-50 text-primary-600 flex items-center justify-center">
              <Tag className="w-3.5 h-3.5" />
            </div>
            Free shipping at {formatMoney(summary.free_shipping_threshold)}
          </span>
          <span className="text-primary-600 bg-primary-50 px-3 py-1 rounded-full">
            {formatMoney(summary.free_shipping_remaining)} away
          </span>
        </div>

        <div className="h-2 bg-neutral-100 rounded-full overflow-hidden">
          <div
            className="h-full bg-linear-to-r from-primary-500 to-accent-500 rounded-full transition-all duration-1000 ease-out relative"
            style={{ width: `${progress}%` }}
          >
            <div className="absolute inset-0 bg-white/20 w-full animate-[shimmer_2s_infinite]" />
          </div>
        </div>
      </div>
    );
  }

  if (summary && qualifiesForFreeShipping) {
    return (
      <div className="bg-linear-to-r from-green-500/10 to-emerald-500/10 border border-emerald-200/50 rounded-3xl p-5 shadow-xs flex items-center gap-4 text-emerald-800 font-bold">
        <div className="w-10 h-10 rounded-full bg-emerald-500 shadow-lg shadow-emerald-500/30 flex items-center justify-center text-white shrink-0">
          <Check className="w-5 h-5" />
        </div>
        <p>You've unlocked Free Shipping!</p>
      </div>
    );
  }

  return null;
}
