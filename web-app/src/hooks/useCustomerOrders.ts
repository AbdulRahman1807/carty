import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { orderService } from '../services/orderService';

/**
 * The signed-in customer's orders for the account page: read each time the Orders tab opens
 * (`isActive`) and again after anything that changes an order, plus which of them are opened out.
 */
export function useCustomerOrders(isActive: boolean) {
  const { data: orders = [], isFetching: loading, refetch } = useQuery({
    queryKey: ['account', 'orders'],
    queryFn: async () => (await orderService.getOrders()).data?.data ?? [],
    enabled: isActive,
    meta: { errorMessage: 'Failed to load orders', alwaysErrorMessage: true },
  });
  const reload = async () => {
    await refetch();
  };
  const [expandedIds, setExpandedIds] = useState<number[]>([]);

  const toggleExpanded = (orderId: number) =>
    setExpandedIds((current) =>
      current.includes(orderId) ? current.filter((id) => id !== orderId) : [...current, orderId]
    );

  return { orders, loading, reload, expandedIds, toggleExpanded };
}
