import { includedGstNote, isTaxInclusive } from '../../utils/tax';
import { toPaise } from '../../lib/money';
import { formatPrice, type ConfirmationState, type OrderDetail } from '../../lib/orderConfirmation';

interface Props {
  order: OrderDetail;
  state: ConfirmationState;
}

/** Subtotal, discount, GST, shipping and the total. */
export default function PaymentBreakdown({ order, state }: Props) {
  const { awaitingCashOnDelivery, isCashOnDelivery } = state;

  return (
    <div className="bg-white rounded-3xl p-6 sm:p-8 border border-neutral-200/80 shadow-sm space-y-4">
      <h2 className="text-lg font-bold text-neutral-900 font-['Outfit'] border-b border-neutral-100 pb-3">
        Payment Breakdown
      </h2>

      <div className="space-y-2.5 text-sm">
        <div className="flex justify-between text-neutral-600">
          <span>Subtotal</span>
          <span className="font-medium text-neutral-900">{formatPrice(order.subtotal)}</span>
        </div>

        {toPaise(order.discount) > 0 && (
          <div className="flex justify-between text-emerald-600 font-medium">
            <span>Discount {order.coupon_code ? `(${order.coupon_code})` : ''}</span>
            <span>-{formatPrice(order.discount)}</span>
          </div>
        )}

        {!isTaxInclusive(order) && (
          <div className="flex justify-between text-neutral-600">
            <span>GST</span>
            <span className="font-medium text-neutral-900">{formatPrice(order.tax)}</span>
          </div>
        )}

        <div className="flex justify-between text-neutral-600">
          <span>Shipping & Delivery</span>
          <span className="font-medium text-neutral-900">
            {toPaise(order.shipping_fee) === 0 ? (
              <span className="text-emerald-600 font-bold uppercase text-xs">Free Shipping</span>
            ) : (
              formatPrice(order.shipping_fee)
            )}
          </span>
        </div>

        <div className="pt-3 border-t border-neutral-200 flex justify-between items-baseline">
          <span className="text-base font-bold text-neutral-900 font-['Outfit']">
            {awaitingCashOnDelivery ? 'To pay on delivery' : isCashOnDelivery ? 'Total (cash on delivery)' : 'Total Paid / Payable'}
          </span>
          <span className="text-xl sm:text-2xl font-extrabold text-neutral-900 font-['Outfit']">
            {formatPrice(order.total)}
          </span>
        </div>
        {toPaise(order.tax) > 0 && isTaxInclusive(order) && (
          <p className="-mt-1 text-right text-xs text-neutral-500">{includedGstNote(order.tax)}</p>
        )}
      </div>
    </div>
  );
}
