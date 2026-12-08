import type { ReactNode } from 'react';
import { AlertTriangle, CheckCircle2 } from 'lucide-react';
import type { OrderQuoteState } from '../../hooks/useOrderQuote';
import type { ShippingFormState } from '../../hooks/useShippingForm';
import { getFlagEmoji } from '../../utils/flags';
import PaymentMethodPicker from './PaymentMethodPicker';
import PinStateNotice from './PinStateNotice';
import PriceChangeBanner from './PriceChangeBanner';

/** The second step: the address and payment method to confirm before placing the order. `actions` are the buttons below it on small screens. */
export default function ReviewStep({ shipping, quote, onEdit, actions }: {
  shipping: ShippingFormState;
  quote: OrderQuoteState;
  /** Go back to change the address. */
  onEdit: () => void;
  actions: ReactNode;
}) {
  const { shippingInfo, countryDetails, pinStateCheck } = shipping;
  const { priceChangeNotice, acceptPriceChange, subtotalShownPaise, discountPaise, authoritativeQuote, paymentMethod, setPaymentMethod, totalPaise } = quote;

  return (
    <div className="space-y-4">
      {/* Price Change Warning & Acceptance Banner */}
      {priceChangeNotice && (
        <PriceChangeBanner
          notice={priceChangeNotice}
          subtotalShownPaise={subtotalShownPaise}
          discountPaise={discountPaise}
          onAccept={acceptPriceChange}
        />
      )}

      <div className="bg-white border border-gray-100 rounded-2xl shadow-sm overflow-hidden">
        <div className="flex items-center gap-3 px-6 py-5 border-b border-gray-100">
          <div className="w-9 h-9 bg-indigo-50 rounded-xl flex items-center justify-center">
            <CheckCircle2 className="w-4 h-4 text-indigo-600" />
          </div>
          <div>
            <h2 className="text-lg font-bold text-gray-900">Review Your Order</h2>
            <p className="text-xs text-gray-400">Verify details before placing your order</p>
          </div>
        </div>

        <div className="px-6 py-5 space-y-5">
        {/* Shipping */}
        <div>
          <div className="flex items-center justify-between mb-2">
            <h3 className="text-sm font-bold text-gray-900">Shipping Address</h3>
            <button
              type="button"
              onClick={onEdit}
              className="text-xs text-indigo-600 hover:text-indigo-700 font-bold"
            >
              Edit
            </button>
          </div>
          <div className="bg-gray-50 rounded-xl p-4 space-y-1.5 text-sm text-gray-600">
            <div className="flex items-center gap-2 mb-1">
              <span className="text-base" role="img" aria-label={shippingInfo.country}>
                {getFlagEmoji(shippingInfo.country)}
              </span>
              <span className="font-semibold text-gray-900">{shippingInfo.fullName}</span>
              <span className="text-xs text-gray-500 font-mono">({shippingInfo.country.toUpperCase()})</span>
            </div>
            <p>{shippingInfo.address}</p>
            <p>{[shippingInfo.city, shippingInfo.state].filter(Boolean).join(', ')} {shippingInfo.zipCode}</p>
            <p>{shippingInfo.email} · {shippingInfo.phone}</p>
            <PinStateNotice check={pinStateCheck} selectedState={shippingInfo.state} />
            {countryDetails && !countryDetails.delivery_supported && (
              <div className="mt-2 inline-flex items-center gap-1.5 text-xs font-semibold text-amber-800 bg-amber-50 px-2.5 py-1 rounded-lg border border-amber-200">
                <AlertTriangle className="w-3.5 h-3.5 text-amber-600" />
                Delivery to {countryDetails.name} is currently unavailable.
              </div>
            )}
          </div>
        </div>

          <PaymentMethodPicker
            paymentMethod={paymentMethod}
            onChange={setPaymentMethod}
            authoritativeQuote={authoritativeQuote}
            totalPaise={totalPaise}
          />
        </div>
      </div>

      <div className="lg:hidden">
        {actions}
      </div>
    </div>
  );
}
