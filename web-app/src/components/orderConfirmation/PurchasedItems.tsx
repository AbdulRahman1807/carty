import { Link } from 'react-router';
import { Package, ShoppingBag } from 'lucide-react';
import { getProductRoute } from '../../config/routes.constants';
import { firstImage, thumbnailUrl } from '../../utils/images';
import { formatPrice, type OrderDetail, type OrderItem } from '../../lib/orderConfirmation';

const getItemImage = (item: OrderItem) => thumbnailUrl(firstImage(item.product?.images)) ?? null;

interface Props {
  order: OrderDetail;
  /** Signed in, so a delivered item offers "Write a review". */
  isAuthenticated: boolean;
}

/** The order's lines. */
export default function PurchasedItems({ order, isAuthenticated }: Props) {
  return (
    <div className="bg-white rounded-3xl p-6 sm:p-8 border border-neutral-200/80 shadow-sm space-y-5">
      <div className="flex items-center justify-between border-b border-neutral-100 pb-4">
        <div className="flex items-center gap-2">
          <Package className="w-5 h-5 text-primary-600" />
          <h2 className="text-lg font-bold text-neutral-900 font-['Outfit']">Purchased Items</h2>
        </div>
        <span className="text-xs font-semibold text-neutral-500">
          {order.order_items?.length || 0} {order.order_items?.length === 1 ? 'item' : 'items'}
        </span>
      </div>

      <div className="divide-y divide-neutral-100">
        {order.order_items?.map((item) => {
          const itemImg = getItemImage(item);
          return (
            <div key={item.id} className="py-4 first:pt-0 last:pb-0 flex items-center justify-between gap-4">
              <div className="flex items-center gap-4 min-w-0">
                {itemImg ? (
                  <img
                    src={itemImg}
                    alt={item.product_name}
                    loading="lazy"
                    decoding="async"
                    className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl object-cover border border-neutral-200/70 shrink-0 bg-neutral-100"
                  />
                ) : (
                  <div className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl bg-neutral-100 text-neutral-400 flex items-center justify-center shrink-0 border border-neutral-200">
                    <ShoppingBag className="w-6 h-6" />
                  </div>
                )}
                <div className="min-w-0">
                  <p className="text-sm sm:text-base font-semibold text-neutral-900 truncate">
                    {item.product_name}
                  </p>
                  <p className="text-xs text-neutral-500 mt-0.5">
                    Qty: <span className="font-semibold text-neutral-700">{item.quantity}</span> × {formatPrice(item.price)}
                  </p>
                  {order.delivered_at && item.product?.slug && isAuthenticated && (
                    <Link to={`${getProductRoute(item.product.slug)}#reviews`} className="mt-1 inline-block text-xs font-semibold text-indigo-600 hover:underline">
                      Write a review
                    </Link>
                  )}
                </div>
              </div>
              <div className="text-right shrink-0">
                <span className="text-sm sm:text-base font-bold text-neutral-900">
                  {formatPrice(item.total)}
                </span>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}
