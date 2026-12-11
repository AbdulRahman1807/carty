import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { orderService } from '../services/orderService';
import { cancelQuestion } from '../lib/customerOrders';
import { apiErrorMessage } from '../utils/apiError';
import type { Money } from '../lib/money';

/** What cancelling needs to know about an order: which one, and whether it was paid. */
export interface CancellableOrder {
  id: number;
  payment_status?: string;
  payment_method?: string;
  total?: Money;
}

/**
 * Cancelling one of the customer's orders: the question is put first ("ask"), and only its
 * confirmation cancels. `reloadOrders` runs after a cancellation. A guest's order is cancelled
 * with its guest token (`getGuestToken`, from the receipt).
 */
export function useCancelOrder(reloadOrders: () => Promise<void>, getGuestToken?: () => string | undefined) {
  const [orderToCancel, setOrderToCancel] = useState<CancellableOrder | null>(null);
  const [cancellingId, setCancellingId] = useState<number | null>(null);

  const ask = (order: CancellableOrder) => setOrderToCancel(order);

  const dismiss = () => setOrderToCancel(null);

  const confirm = async () => {
    if (!orderToCancel) return;

    setCancellingId(orderToCancel.id);

    try {
      const res = await orderService.cancelOrder(orderToCancel.id, getGuestToken?.());

      if (res.success) {
        toast.success('Order cancelled successfully');
        reloadOrders();
      } else {
        toast.error(res.message || 'Failed to cancel order');
      }
    } catch (error: unknown) {
      toast.error(apiErrorMessage(error, 'Failed to cancel order'));
    } finally {
      // However it ended, the question is answered: left open it would hold no order to cancel.
      setCancellingId(null);
      setOrderToCancel(null);
    }
  };

  return {
    isQuestionOpen: orderToCancel !== null,
    question: orderToCancel ? cancelQuestion(orderToCancel) : '',
    cancellingId, ask, dismiss, confirm,
  };
}
