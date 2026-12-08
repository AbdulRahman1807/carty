import { useCallback, useEffect, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import type { Order } from '../api/order';
import { orderService } from '../services/orderService';

/**
 * The signed-in customer's orders for the account page: read each time the Orders tab opens
 * (`isActive`) and again after anything that changes an order, plus which of them are opened out.
 */
export function useCustomerOrders(isActive: boolean) {
  const [orders, setOrders] = useState<Order[]>([]);
  const [loading, setLoading] = useState(false);
  const [expandedIds, setExpandedIds] = useState<number[]>([]);

  const reload = useCallback(async () => {
    setLoading(true);
    try {
      const res = await orderService.getOrders();
      if (res.success) {
        setOrders(res.data?.data || []);
      }
    } catch {
      toast.error('Failed to load orders');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (isActive) reload();
  }, [isActive, reload]);

  const toggleExpanded = (orderId: number) =>
    setExpandedIds((current) =>
      current.includes(orderId) ? current.filter((id) => id !== orderId) : [...current, orderId]
    );

  return { orders, loading, reload, expandedIds, toggleExpanded };
}
