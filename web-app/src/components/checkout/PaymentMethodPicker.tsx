import { Banknote, CreditCard } from 'lucide-react';
import { useStorefront } from '../../contexts/useStorefront';
import { formatPaise } from '../../lib/money';
import type { OrderQuote, PaymentMethod } from '../../services/orderService';

/** How the customer pays: online through Razorpay, or in cash on delivery where the store and the quote allow it. */
export default function PaymentMethodPicker({ paymentMethod, onChange, authoritativeQuote, totalPaise }: {
  paymentMethod: PaymentMethod;
  onChange: (method: PaymentMethod) => void;
  authoritativeQuote: OrderQuote | null;
  totalPaise: number;
}) {
  const { config: storefront } = useStorefront();

  return (
    <fieldset>
      <legend className="text-sm font-bold text-gray-900 mb-2">Payment</legend>
      <div className="grid gap-3 sm:grid-cols-2">
        <label className={`flex cursor-pointer items-start gap-3 rounded-xl border p-4 transition-colors ${paymentMethod === 'online' ? 'border-indigo-500 bg-indigo-50/60 ring-1 ring-indigo-500' : 'border-gray-200 hover:border-indigo-300'}`}>
          <input
            type="radio"
            name="payment_method"
            value="online"
            checked={paymentMethod === 'online'}
            onChange={() => onChange('online')}
            className="mt-1 accent-indigo-600"
          />
          <span>
            <span className="flex items-center gap-1.5 text-sm font-semibold text-gray-900">
              <CreditCard className="w-4 h-4 text-indigo-600" /> Pay online
            </span>
            <span className="block text-xs text-gray-500 mt-0.5">UPI, cards, net banking or wallets, through Razorpay</span>
          </span>
        </label>
        {storefront?.policies?.cash_on_delivery && (
          <label
            className={`flex items-start gap-3 rounded-xl border p-4 transition-colors ${
              !authoritativeQuote?.cash_on_delivery?.available
                ? 'cursor-not-allowed border-gray-200 bg-gray-50 opacity-70'
                : paymentMethod === 'cash_on_delivery'
                  ? 'cursor-pointer border-indigo-500 bg-indigo-50/60 ring-1 ring-indigo-500'
                  : 'cursor-pointer border-gray-200 hover:border-indigo-300'
            }`}
          >
            <input
              type="radio"
              name="payment_method"
              value="cash_on_delivery"
              checked={paymentMethod === 'cash_on_delivery'}
              disabled={!authoritativeQuote?.cash_on_delivery?.available}
              onChange={() => onChange('cash_on_delivery')}
              className="mt-1 accent-indigo-600"
            />
            <span>
              <span className="flex items-center gap-1.5 text-sm font-semibold text-gray-900">
                <Banknote className="w-4 h-4 text-emerald-600" /> Cash on delivery
              </span>
              <span className="block text-xs text-gray-500 mt-0.5">
                {authoritativeQuote?.cash_on_delivery?.available
                  ? `Pay ${formatPaise(totalPaise, { showPaise: true })} in cash to the courier when it arrives`
                  : authoritativeQuote?.cash_on_delivery?.reason || 'Not available for this order'}
              </span>
            </span>
          </label>
        )}
      </div>
    </fieldset>
  );
}
