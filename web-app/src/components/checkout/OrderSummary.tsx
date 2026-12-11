import { Link } from 'react-router';
import { CheckCircle2 } from 'lucide-react';
import type { ReactNode } from 'react';
import { ROUTES } from '../../config/routes.constants';
import { useStorefront } from '../../contexts/useStorefront';
import type { OrderQuoteState } from '../../hooks/useOrderQuote';
import type { CheckoutStep, SummaryLine } from '../../lib/checkout';
import { formatMoney, formatPaise, paiseToDecimal } from '../../lib/money';
import { returnWindowDays } from '../../lib/policies';
import { includedGstNote } from '../../utils/tax';
import CouponBox from './CouponBox';

/** The sidebar: the items, a coupon on the review, the amounts, and the consumer disclosures. `actions` are the buttons at its foot. */
export default function OrderSummary({ step, itemCount, lines, quote, signedIn, placingOrder, actions }: {
  step: CheckoutStep;
  itemCount: number;
  lines: SummaryLine[];
  quote: OrderQuoteState;
  signedIn: boolean;
  placingOrder: boolean;
  actions: ReactNode;
}) {
  const { config: storefront } = useStorefront();
  const returnDays = returnWindowDays(storefront?.policies);
  const {
    authoritativeQuote, paymentMethod, couponCode, couponInput, setCouponInput, couponError, applyingCoupon, applyCoupon,
    subtotalShownPaise, discountPaise, shippingPaise, taxPaise, totalPaise, taxIsInclusive,
  } = quote;

  return (
    <div className="bg-white border border-gray-100 rounded-2xl shadow-sm overflow-hidden sticky top-24">
      <div className="px-6 py-5 border-b border-gray-100">
        <h3 className="text-base font-bold text-gray-900">Order Summary</h3>
        <p className="text-xs text-gray-400 mt-0.5">{itemCount} item{itemCount !== 1 ? 's' : ''}</p>
      </div>

      <div className="px-6 py-4 space-y-3 max-h-52 overflow-y-auto border-b border-gray-100">
        {lines.map((item) => (
          <div key={item.key} className="flex justify-between items-start gap-2">
            <div className="flex-1 min-w-0">
              <p className="text-sm font-semibold text-gray-900 truncate">{item.product_name}</p>
              <p className="text-xs text-gray-400">
                Qty: {item.quantity}
                {item.variant_name ? ` · ${item.variant_name}` : ''}
              </p>
            </div>
            <p className="text-sm font-bold text-gray-900 flex-shrink-0">{formatMoney(item.total)}</p>
          </div>
        ))}
      </div>

      {step === 'review' && authoritativeQuote && (
      <CouponBox
        signedIn={signedIn}
        couponCode={couponCode}
        couponInput={couponInput}
        couponError={couponError}
        applyingCoupon={applyingCoupon}
        placingOrder={placingOrder}
        onInputChange={setCouponInput}
        onApply={applyCoupon}
      />
    )}

    <div className="px-6 py-4 space-y-3 border-b border-gray-100">
        <div className="flex justify-between text-sm text-gray-600">
          <span>Subtotal</span>
          <span className="font-semibold text-gray-900">{formatPaise(subtotalShownPaise)}</span>
        </div>
        {discountPaise > 0 && (
          <div className="flex justify-between text-sm text-emerald-700">
            <span>Discount{couponCode ? ` (${couponCode})` : ''}</span>
            <span className="font-semibold">−{formatPaise(discountPaise, { showPaise: true })}</span>
          </div>
        )}
        <div className="flex justify-between items-start text-sm text-gray-600">
          <div className="flex flex-col">
            <span>{authoritativeQuote ? 'Shipping' : 'Shipping (estimate)'}</span>
            {authoritativeQuote?.estimated_delivery_label && (
              <span className="text-[11px] text-indigo-600 font-medium">
                {authoritativeQuote.estimated_delivery_label}
              </span>
            )}
          </div>
          {shippingPaise === 0 ? (
            <span className="text-emerald-600 font-bold text-xs px-2 py-0.5 bg-emerald-50 border border-emerald-200 rounded-full">FREE</span>
          ) : (
            <span className="font-semibold text-gray-900">{formatPaise(shippingPaise)}</span>
          )}
        </div>
        {!taxIsInclusive && (
          <div className="flex justify-between text-sm text-gray-600">
            <span>{authoritativeQuote ? 'GST' : 'GST (estimate)'}</span>
            <span className="font-semibold text-gray-900">{formatPaise(taxPaise, { showPaise: true })}</span>
          </div>
        )}
      </div>

      <div className="px-6 py-4 border-b border-gray-100">
        <div className="flex justify-between items-center">
          <span className="text-sm font-bold text-gray-900">Total</span>
          <span className="text-2xl font-bold text-indigo-600">{formatPaise(totalPaise, { showPaise: true })}</span>
        </div>
        {taxIsInclusive && taxPaise > 0 && (
          <p className="mt-1 text-right text-xs text-gray-500">{includedGstNote(paiseToDecimal(taxPaise))}</p>
        )}
      </div>

      <div className="px-6 py-4 space-y-3">
        <div className="flex items-start gap-2.5 p-3 bg-emerald-50 border border-emerald-100 rounded-xl">
          <CheckCircle2 className="w-4 h-4 text-emerald-500 mt-0.5 flex-shrink-0" />
          <div>
            <p className="text-xs font-bold text-emerald-900">100% Secure Checkout</p>
            <p className="text-xs text-emerald-600">
              {paymentMethod === 'cash_on_delivery'
                ? 'Nothing to pay now: the courier collects the total on delivery'
                : 'Encrypted payment via RBI-regulated Razorpay'}
            </p>
          </div>
        </div>

        {/* Statutory Consumer Disclosures */}
        <div className="p-3 bg-neutral-50 border border-neutral-200/80 rounded-xl text-[11px] text-neutral-600 leading-relaxed space-y-1.5">
          <p>
            By clicking <strong>Place Order</strong>, you agree to our{' '}
            <Link to={ROUTES.TERMS} target="_blank" className="text-indigo-600 underline font-medium">Terms</Link>,{' '}
            <Link to={ROUTES.PRIVACY} target="_blank" className="text-indigo-600 underline font-medium">Privacy Policy</Link>,{' '}
            <Link to={ROUTES.SHIPPING_POLICY} target="_blank" className="text-indigo-600 underline font-medium">Shipping Policy</Link>, and{' '}
            <Link to={ROUTES.REFUND_POLICY} target="_blank" className="text-indigo-600 underline font-medium">Return Policy</Link>.
          </p>
          <p className="text-neutral-500">
            Pre-dispatch cancellation available without fees.
            {returnDays !== null && ` Delivered orders include a ${returnDays}-day return window.`}
          </p>
        </div>
      </div>

      <div className="hidden lg:block">
        {actions}
      </div>
    </div>
  );
}
