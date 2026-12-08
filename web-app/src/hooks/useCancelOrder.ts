import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { orderService } from '../services/orderService';
import { apiErrorMessage } from '../utils/apiError';

/**
 * Cancelling one of the customer's orders: the question is put first ("ask"), and only its
 * confirmation cancels. `reloadOrders` runs after a cancellation.
 */
export function useCancelOrder(reloadOrders: () => Promise<void>) {
  const [isQuestionOpen, setIsQuestionOpen] = useState(false);
  const [orderToCancel, setOrderToCancel] = useState<number | null>(null);
  const [cancellingId, setCancellingId] = useState<number | null>(null);

  const ask = (orderId: number) => {
    setOrderToCancel(orderId);
    setIsQuestionOpen(true);
  };

  const dismiss = () => {
    setIsQuestionOpen(false);
    setOrderToCancel(null);
  };

  const confirm = async () => {
    if (!orderToCancel) return;

    setCancellingId(orderToCancel);

    try {
      const res = await orderService.cancelOrder(orderToCancel);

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
      setIsQuestionOpen(false);
      setCancellingId(null);
      setOrderToCancel(null);
    }
  };

  return { isQuestionOpen, cancellingId, ask, dismiss, confirm };
}
