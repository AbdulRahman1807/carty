import { MapPin } from 'lucide-react';
import type { Order } from '../../api/order';
import { formatMoney, toPaise } from '../../lib/money';
import { includedGstNote, isTaxInclusive } from '../../utils/tax';
import OrderReturnSummary from '../orders/OrderReturnSummary';

/** An order opened out: where it goes, what is in it, its returns and how the total is made up. */
export default function OrderDetails({ order }: { order: Order }) {
  return (
      <div className="mt-5 border-t border-neutral-100 pt-5 space-y-4 animate-fade-in">
        {order.shipping_address && (
          <div className="bg-neutral-50 rounded-2xl p-4 border border-neutral-100 text-xs text-neutral-600">
            <p className="font-bold text-neutral-900 flex items-center gap-1.5 mb-1">
              <MapPin className="w-3.5 h-3.5 text-primary-600" /> Delivery Address
            </p>
            <p className="font-semibold text-neutral-800">{order.shipping_address.full_name}</p>
            {order.shipping_address.phone && <p>📞 {order.shipping_address.phone}</p>}
            <p>{order.shipping_address.address}</p>
            <p>{[order.shipping_address.city, order.shipping_address.state].filter(Boolean).join(", ")} - {order.shipping_address.zip_code}</p>
          </div>
        )}

        <div>
          <p className="text-xs font-bold uppercase tracking-widest text-neutral-400 mb-3 px-1">
            Ordered Items
          </p>
          <div className="space-y-2.5">
            {(order.order_items || []).map((item) => (
              <div
                key={item.id}
                className="flex items-center justify-between gap-4 rounded-2xl bg-neutral-50 border border-neutral-100 px-5 py-3.5"
              >
                <div className="min-w-0">
                  <p className="text-sm font-bold text-neutral-900">
                    {item.product_name}
                  </p>
                  {item.variant_name && (
                    <p className="text-xs text-neutral-500 font-normal">
                      Variant: {item.variant_name}
                    </p>
                  )}
                  <p className="text-xs font-medium text-neutral-500 mt-0.5">
                    Qty: {item.quantity} · Rate: {formatMoney(item.price)}
                  </p>
                </div>
                <p className="text-base font-bold text-neutral-900 whitespace-nowrap">
                  {formatMoney(item.total)}
                </p>
              </div>
            ))}
          </div>
        </div>

        <OrderReturnSummary returns={order.order_returns || []} />

        {/* Itemized Pricing Breakdown */}
        <div className="bg-neutral-50 rounded-2xl p-4 border border-neutral-100 text-xs space-y-1.5">
          <div className="flex justify-between text-neutral-600">
            <span>Subtotal</span>
            <span className="font-semibold text-neutral-800">{formatMoney(order.subtotal)}</span>
          </div>
          {toPaise(order.shipping_fee) > 0 && (
            <div className="flex justify-between text-neutral-600">
              <span>Shipping Fee</span>
              <span className="font-semibold text-neutral-800">{formatMoney(order.shipping_fee)}</span>
            </div>
          )}
          {toPaise(order.discount) > 0 && (
            <div className="flex justify-between text-emerald-600 font-medium">
              <span>Discount {order.coupon_code ? `(${order.coupon_code})` : ""}</span>
              <span>-{formatMoney(order.discount)}</span>
            </div>
          )}
          {toPaise(order.tax) > 0 && !isTaxInclusive(order) && (
            <div className="flex justify-between text-neutral-600">
              <span>GST</span>
              <span className="font-semibold text-neutral-800">{formatMoney(order.tax)}</span>
            </div>
          )}
          <div className="flex justify-between text-sm font-bold text-neutral-900 pt-1.5 border-t border-neutral-200">
            <span>Total</span>
            <span className="text-primary-600">{formatMoney(order.total)}</span>
          </div>
          {toPaise(order.tax) > 0 && isTaxInclusive(order) && (
            <p className="text-right text-xs text-neutral-500">{includedGstNote(order.tax)}</p>
          )}
        </div>
      </div>
  );
}
