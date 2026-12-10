import { useCallback, useEffect, useState } from 'react';
import { useLocation } from 'react-router';
import { useCart } from '../contexts/useCart';
import { orderService } from '../services/orderService';
import type { ApiError } from '../api/apiService';
import { apiErrorMessage } from '../utils/apiError';
import { paidOrderNumber, type OrderDetail } from '../lib/orderConfirmation';

/**
 * Loads the order the confirmation page shows, with a guest's access token when there is one,
 * and once the order is paid takes the items it bought out of the cart.
 */
export function useOrderConfirmation(orderNumber: string | undefined) {
  const location = useLocation();
  const [order, setOrder] = useState<OrderDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorCode, setErrorCode] = useState<number | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  // Retrieve guest token from location state (memory) or scoped sessionStorage (tab-scoped)
  const getGuestToken = useCallback((): string | undefined => {
    // Only accept location.state token if it explicitly matches this orderNumber
    if (location.state?.guestToken && (!location.state?.orderNumber || location.state.orderNumber === orderNumber)) {
      return location.state.guestToken;
    }

    if (typeof window !== 'undefined' && orderNumber) {
      try {
        // Strictly scoped to this exact orderNumber
        return sessionStorage.getItem(`guest_order_token_${orderNumber}`) || undefined;
      } catch {
        return undefined;
      }
    }
    return undefined;
  }, [location.state, orderNumber]);

  const fetchOrder = useCallback(async (isPolling = false) => {
    if (!orderNumber) {
      setErrorCode(404);
      setErrorMessage('Order number is required.');
      setLoading(false);
      return;
    }

    if (!isPolling) setLoading(true);
    setErrorMessage(null);
    setErrorCode(null);

    const token = getGuestToken();

    try {
      const response = await orderService.getOrder<OrderDetail>(orderNumber, token);
      const orderData = response.data;
      if (response.success && orderData) {
        setOrder(orderData);

        // Store token in tab-scoped sessionStorage for page refresh resilience
        if (token && typeof window !== 'undefined') {
          try {
            sessionStorage.setItem(`guest_order_token_${orderData.order_number}`, token);
          } catch {
            // Ignore storage restrictions
          }
        }
      } else {
        setErrorCode(response.status || 400);
        setErrorMessage(response.message || 'Unable to retrieve order details.');
      }
    } catch (err: unknown) {
      setErrorCode((err as Partial<ApiError> | null)?.status || 500);
      setErrorMessage(apiErrorMessage(err, 'Failed to load order.'));
    } finally {
      if (!isPolling) setLoading(false);
    }
  }, [orderNumber, getGuestToken]);

  useEffect(() => {
    fetchOrder();
  }, [fetchOrder]);

  // Once this order is paid (at checkout, by retrying from this receipt, or after the bank
  // confirms), the items it bought leave the cart. Guarded per order number, so re-opening an
  // old receipt never removes items the customer has added again since.
  const { removePurchasedItems } = useCart();
  const paid = paidOrderNumber(order);
  useEffect(() => {
    if (!paid || !order) return;
    void removePurchasedItems(
      paid,
      (order.order_items || []).map((item) => ({ product_variant_id: item.product_variant_id ?? null, quantity: item.quantity }))
    );
    // Runs once per paid order number; `order` is read only for its items.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [paid, removePurchasedItems]);

  return { order, loading, errorCode, errorMessage, fetchOrder, getGuestToken };
}
