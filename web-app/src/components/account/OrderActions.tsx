import { CreditCard, Undo2 } from 'lucide-react';
import { Link } from 'react-router';
import type { Order } from '../../api/order';
import { getOrderConfirmationRoute } from '../../config/routes.constants';
import { canBuyAgain, canCancelOrder, paymentAction, returnsClosedOn } from '../../lib/customerOrders';

export interface OrderActionsProps {
  order: Order;
  payingOrderId: number | null;
  onPay: (order: Order) => void;
  reorderingId: number | null;
  onBuyAgain: (order: Order) => void;
  cancellingId: number | null;
  onCancel: (order: Order) => void;
  onRequestReturn: (order: Order) => void;
}

/** What the customer can do with one order: open it, pay for it, buy it again, return it or cancel it. */
export default function OrderActions({
  order, payingOrderId, onPay, reorderingId, onBuyAgain, cancellingId, onCancel, onRequestReturn,
}: OrderActionsProps) {
  const payment = paymentAction(order);
  const returnsClosed = returnsClosedOn(order);

  return (
    <div className="flex items-center gap-2">
      {/* The order's own page: its summary, tracking and invoice. */}
      <Link
        to={getOrderConfirmationRoute(order.order_number)}
        className="inline-flex items-center gap-1.5 text-xs font-bold text-neutral-700 bg-neutral-100 hover:bg-neutral-200 px-4 py-2 rounded-xl transition-colors"
      >
        View order
      </Link>
      {/* Payment Resumption Button: strictly for non-expired pending & unpaid orders */}
      {payment === 'expired' && (
        <span className="inline-flex items-center text-xs font-semibold text-neutral-500 bg-neutral-100 px-3 py-1.5 rounded-xl">
          Expired
        </span>
      )}
      {payment === 'confirming' && (
        <span className="inline-flex items-center text-xs font-semibold text-amber-700 bg-amber-50 px-3 py-1.5 rounded-xl">
          Confirming payment
        </span>
      )}
      {payment === 'pay' && (
        <button
          type="button"
          disabled={payingOrderId === order.id}
          onClick={() => onPay(order)}
          className="inline-flex items-center gap-1.5 text-xs font-bold text-white bg-indigo-600 hover:bg-indigo-500 px-4 py-2 rounded-xl transition-colors shadow-sm disabled:opacity-50"
        >
          <CreditCard className="w-3.5 h-3.5" />
          {payingOrderId === order.id ? "Launching..." : "Complete Payment Now"}
        </button>
      )}

      {canBuyAgain(order) && (
        <button
          type="button"
          disabled={reorderingId === order.id}
          onClick={() => onBuyAgain(order)}
          className="inline-flex items-center gap-1.5 text-xs font-bold text-neutral-800 bg-neutral-100 hover:bg-neutral-200 px-4 py-2 rounded-xl transition-colors disabled:opacity-50"
        >
          {reorderingId === order.id ? "Adding..." : "Buy again"}
        </button>
      )}
      {order.return_options?.eligible && (
        <button
          type="button"
          onClick={() => onRequestReturn(order)}
          className="inline-flex items-center gap-1.5 text-xs font-bold text-primary-700 bg-primary-50 hover:bg-primary-100 px-4 py-2 rounded-xl transition-colors"
        >
          <Undo2 className="w-3.5 h-3.5" />
          Request return
        </button>
      )}
      {returnsClosed && (
        <span className="text-xs text-neutral-500">
          Returns closed {new Date(returnsClosed).toLocaleDateString("en-IN", { day: "numeric", month: "short" })}
        </span>
      )}

      {/* A held checkout, or any confirmed order not yet shipped, can be cancelled (a paid one is refunded). */}
      {canCancelOrder(order) && (
        <button
          disabled={cancellingId === order.id}
          onClick={() => onCancel(order)}
          className="text-xs font-bold text-red-600 hover:text-red-700 bg-red-50 hover:bg-red-100 px-4 py-2 rounded-xl transition-colors disabled:opacity-50"
        >
          {cancellingId === order.id
            ? "Cancelling..."
            : "Cancel Order"}
        </button>
      )}
    </div>
  );
}
