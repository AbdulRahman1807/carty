import { Package } from 'lucide-react';
import { Link } from 'react-router';
import type { Order } from '../../api/order';
import { ROUTES } from '../../config/routes.constants';
import { OrderRowSkeleton } from '../ui/Skeleton';
import OrderCard from './OrderCard';
import type { OrderActionsProps } from './OrderActions';

/** The Orders tab: the customer's orders, newest first as the store sends them. */
export default function OrdersTab({ orders, loading, expandedIds, onToggle, actions }: {
  orders: Order[];
  loading: boolean;
  expandedIds: number[];
  onToggle: (orderId: number) => void;
  actions: Omit<OrderActionsProps, 'order'>;
}) {
  return (
    <div className="space-y-4 animate-fade-in">

      <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden">
        <div className="px-4 sm:px-6 lg:px-8 py-6">

          {loading ? (
            <div className="space-y-4">
              {[0, 1, 2].map(i => (
                <OrderRowSkeleton key={i} />
              ))}
            </div>
          ) : orders.length === 0 ? (
            <div className="text-center py-20 px-4">
              <div className="w-20 h-20 bg-primary-50 rounded-full flex items-center justify-center mx-auto mb-6">
                <Package className="w-10 h-10 text-primary-400" />
              </div>
              <h4 className="text-2xl font-display font-bold text-neutral-900 mb-3">
                No orders yet
              </h4>
              <p className="text-neutral-500 mb-8 max-w-sm mx-auto">
                When you place an order, it will appear here so you can track its progress securely.
              </p>
              <Link to={ROUTES.PRODUCTS}>
                <button className="px-8 py-3.5 bg-gradient-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white rounded-2xl font-bold transition-all shadow-md">
                  Start Shopping
                </button>
              </Link>
            </div>
          ) : (
            <div className="space-y-6">
          {orders.map((order) => (
            <OrderCard
              key={order.id}
              order={order}
              isExpanded={expandedIds.includes(order.id)}
              onToggle={() => onToggle(order.id)}
              {...actions}
            />
          ))}
            </div>
          )}

        </div>
      </div>
    </div>
  );
}
