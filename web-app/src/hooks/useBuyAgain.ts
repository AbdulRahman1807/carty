import { useState } from 'react';
import { useNavigate } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import type { Order } from '../api/order';
import { ROUTES } from '../config/routes.constants';
import { useCart } from '../contexts/useCart';
import { reorderOutcome } from '../lib/customerOrders';
import { cartService } from '../services/cartService';
import { apiErrorMessage } from '../utils/apiError';

/** "Buy again": an order's products go back in the cart, as far as they can still be bought, and the customer is taken to it. */
export function useBuyAgain() {
  const { refreshCart } = useCart();
  const navigate = useNavigate();
  const [reorderingId, setReorderingId] = useState<number | null>(null);

  const buyAgain = async (order: Order) => {
    setReorderingId(order.id);
    try {
      const res = await cartService.reorder(order.id);
      await refreshCart();
      const outcome = reorderOutcome(res.data);
      toast[outcome.level](outcome.message);
      if (outcome.addedAny) navigate(ROUTES.CART);
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Couldn't add this order to your cart"));
    } finally {
      setReorderingId(null);
    }
  };

  return { reorderingId, buyAgain };
}
