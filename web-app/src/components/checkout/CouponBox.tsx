import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';

/** The discount code on the review: a prompt to sign in, the applied code, or a field to enter one. */
export default function CouponBox({ signedIn, couponCode, couponInput, couponError, applyingCoupon, placingOrder, onInputChange, onApply }: {
  signedIn: boolean;
  couponCode: string | null;
  couponInput: string;
  couponError: string | null;
  applyingCoupon: boolean;
  placingOrder: boolean;
  onInputChange: (value: string) => void;
  /** Apply this code, or remove the applied one (null). */
  onApply: (code: string | null) => void;
}) {
  return (
    <div className="px-6 py-4 border-b border-gray-100">
      {!signedIn ? (
        <p className="text-sm text-gray-600">
          Have a coupon?{' '}
          <Link to={ROUTES.LOGIN} state={{ from: { pathname: ROUTES.CHECKOUT } }} className="font-semibold text-indigo-600 hover:underline">
            Sign in
          </Link>{' '}
          to use it.
        </p>
      ) : couponCode ? (
        <div className="flex items-center justify-between gap-2 text-sm">
          <span className="text-emerald-700">
            Coupon <span className="font-mono font-semibold">{couponCode}</span> applied
          </span>
          <button
            type="button"
            onClick={() => onApply(null)}
            disabled={applyingCoupon || placingOrder}
            className="text-xs font-semibold text-gray-500 hover:text-red-600 disabled:opacity-50"
          >
            Remove
          </button>
        </div>
      ) : (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            const code = couponInput.trim().toUpperCase();
            if (code) onApply(code);
          }}
          className="flex gap-2"
        >
          <label htmlFor="checkout-coupon" className="sr-only">Coupon code</label>
          <input
            id="checkout-coupon"
            value={couponInput}
            onChange={(e) => onInputChange(e.target.value)}
            placeholder="Coupon code"
            autoComplete="off"
            className="flex-1 min-w-0 rounded-lg border border-gray-300 px-3 py-2 text-sm uppercase placeholder:normal-case"
          />
          <button
            type="submit"
            disabled={applyingCoupon || placingOrder || !couponInput.trim()}
            className="rounded-lg bg-gray-900 px-4 py-2 text-sm font-semibold text-white disabled:opacity-50"
          >
            {applyingCoupon ? 'Applying…' : 'Apply'}
          </button>
        </form>
      )}
      {couponError && <p className="mt-2 text-xs text-red-600" role="alert">{couponError}</p>}
    </div>
  );
}
