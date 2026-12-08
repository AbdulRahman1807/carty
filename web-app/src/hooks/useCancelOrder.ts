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
        setIsQuestionOpen(false);
        reloadOrders();
      } else {
        toast.error(res.message || 'Failed to cancel order');
        setIsQuestionOpen(false);
      }
    } catch (error: unknown) {
      toast.error(apiErrorMessage(error, 'Failed to cancel order'));
    } finally {
      setCancellingId(null);
      setOrderToCancel(null);
    }
  };

  return { isQuestionOpen, cancellingId, ask, dismiss, confirm };
}
