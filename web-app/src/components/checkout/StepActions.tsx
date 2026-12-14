import { Link } from 'react-router';
import { ArrowLeft, ArrowRight, CheckCircle2 } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import type { CheckoutStep, PriceChangeNotice } from '../../lib/checkout';

/**
 * The buttons that move checkout on: Back to Cart and Review Order on the shipping step, Back and
 * Place Order on the review. They appear below the form on small screens and in the order summary
 * (sidebar) on large ones.
 */
export default function StepActions({ step, sidebar = false, validatingQuote, applyingCoupon, placingOrder, priceChangeNotice, onBack, onPlaceOrder }: {
  step: CheckoutStep;
  sidebar?: boolean;
  validatingQuote: boolean;
  /** A code is being priced: the total to place the order at isn't known until it answers. */
  applyingCoupon: boolean;
  placingOrder: boolean;
  priceChangeNotice: PriceChangeNotice | null;
  onBack: () => void;
  onPlaceOrder: () => void;
}) {
  const wrapperClass = sidebar
    ? 'flex flex-col gap-3 border-t border-gray-100 px-6 py-5'
    : 'flex justify-between pt-2';

  if (step === 'shipping') {
    return (
      <div className={wrapperClass}>
        <Link to={ROUTES.CART} className={sidebar ? 'block order-1' : ''}>
          <button
            type="button"
            className={`inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors ${sidebar
              ? 'w-full px-5 py-3 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
              : 'px-5 py-2.5 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
              }`}
          >
            <ArrowLeft className="w-4 h-4" /> Back to Cart
          </button>
        </Link>
        <button
          type="submit"
          form="checkout-shipping-form"
          disabled={validatingQuote}
          className={`inline-flex items-center justify-center gap-2 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold transition-colors shadow-xs shadow-indigo-200 disabled:opacity-70 disabled:cursor-not-allowed ${sidebar ? 'order-2 w-full px-6 py-3' : 'px-6 py-2.5'
            }`}
        >
          {validatingQuote ? (
            <>
              <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
              </svg>
              Verifying Prices…
            </>
          ) : (
            <>Review Order <ArrowRight className="w-4 h-4" /></>
          )}
        </button>
      </div>
    );
  }

  return (
    <div className={wrapperClass}>
      <button
        type="button"
        onClick={onBack}
        className={`inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors ${sidebar
          ? 'order-1 w-full px-5 py-3 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
          : 'px-5 py-2.5 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
          }`}
      >
        <ArrowLeft className="w-4 h-4" /> Back
      </button>
      <button
        type="button"
        onClick={onPlaceOrder}
        disabled={placingOrder || applyingCoupon || Boolean(priceChangeNotice && !priceChangeNotice.acknowledged)}
        className={`inline-flex items-center justify-center gap-2 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold transition-colors shadow-xs shadow-indigo-200 disabled:opacity-70 disabled:cursor-not-allowed ${sidebar ? 'order-2 w-full px-8 py-3' : 'px-8 py-3'
          }`}
      >
        {placingOrder ? (
          <>
            <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
              <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
              <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
            </svg>
            Placing Order…
          </>
        ) : (
          <>Place Order <CheckCircle2 className="w-4 h-4" /></>
        )}
      </button>
    </div>
  );
}
