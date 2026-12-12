import { ChevronDown, ChevronUp, Image as ImageIcon } from 'lucide-react';
import type { Order, OrderItem } from '../../api/order';
import { moreItemsLabel, orderStatusClass, orderStatusLabel } from '../../lib/customerOrders';
import { formatMoney, toPaise } from '../../lib/money';
import { firstImage, thumbnailUrl } from '../../utils/images';
import OrderActions, { type OrderActionsProps } from './OrderActions';
import OrderDetails from './OrderDetails';

const getOrderItemImage = (item: OrderItem) => thumbnailUrl(firstImage(item.product?.images)) ?? null;

/** One order in the customer's list: what it was, what it cost, what can be done with it, and (opened out) its details. */
export default function OrderCard({ order, isExpanded, onToggle, ...actions }: {
  order: Order;
  isExpanded: boolean;
  onToggle: () => void;
} & Omit<OrderActionsProps, 'order'>) {
  const firstItem = order.order_items?.[0];
  const previewImage = getOrderItemImage(firstItem);

  return (
    <div
      className={`border rounded-3xl p-5 sm:p-6 transition-all duration-300 ${isExpanded ? 'border-primary-200 shadow-md bg-white' : 'border-neutral-100 bg-white hover:border-primary-100 hover:shadow-xs'}`}
    >

      <div className="flex flex-col sm:flex-row sm:items-start justify-between gap-4 mb-4">
        <button
          type="button"
          onClick={onToggle}
          className="flex flex-1 items-start gap-4 text-left sm:pr-4"
        >
          <div className="w-16 h-16 sm:w-20 sm:h-20 rounded-2xl overflow-hidden border border-neutral-200 bg-neutral-50 shadow-xs flex items-center justify-center shrink-0">
            {previewImage ? (
              <img
                src={previewImage}
                alt={firstItem?.product_name || 'Ordered product'}
                className="w-full h-full object-cover"
              />
            ) : (
              <ImageIcon className="w-7 h-7 text-neutral-300" />
            )}
          </div>
          <div className="min-w-0">
            <p className="font-display font-bold text-lg text-neutral-900 wrap-break-word">
              Order #{order.order_number}
            </p>
            {firstItem?.product_name && (
              <p className="mt-1 text-sm font-medium text-neutral-500 truncate">
                {firstItem.product_name}
                {moreItemsLabel(order.order_items?.length)}
              </p>
            )}
            <p className="mt-2 flex items-center gap-1.5 text-xs text-primary-600 font-bold bg-primary-50 w-fit px-2.5 py-1 rounded-lg">
              {isExpanded ? <ChevronUp className="w-3.5 h-3.5" /> : <ChevronDown className="w-3.5 h-3.5" />}
              {isExpanded ? 'Hide items' : 'View structured items'}
            </p>
          </div>
        </button>

        <div className="flex items-center gap-3 self-start sm:self-auto">
          <span className={`inline-flex items-center px-3 py-1 text-xs font-bold rounded-xl border uppercase tracking-wider ${orderStatusClass(order.status)}`}>
            {orderStatusLabel(order.status)}
          </span>
        </div>
      </div>

      <div className="flex items-center justify-between border-t border-neutral-100 pt-4 mt-2">
        <div className="flex flex-col sm:flex-row sm:items-center gap-1 sm:gap-4 text-xs font-medium text-neutral-500">
          <span className="text-base text-neutral-900">
            Total: <span className="font-bold text-xl ml-1">{formatMoney(order.total)}</span>
          </span>
          {toPaise(order.amount_due_on_delivery) > 0 && (
            <span className="sm:border-l sm:border-neutral-200 sm:pl-4 text-emerald-700 font-semibold">
              Cash on delivery: pay {formatMoney(order.amount_due_on_delivery)} when it arrives
            </span>
          )}
          {order.created_at && (
            <span className="sm:border-l sm:border-neutral-200 sm:pl-4">
              {new Date(order.created_at).toLocaleDateString("en-IN", {
                day: "numeric",
                month: "long",
                year: "numeric"
              })}
            </span>
          )}
        </div>
        <OrderActions order={order} {...actions} />
      </div>

      {isExpanded && <OrderDetails order={order} />}
    </div>
  );
}
