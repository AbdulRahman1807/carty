import { Link } from 'react-router';
import { AlertCircle, Minus, Plus, ShoppingBag, Tag, Trash2 } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import type { CartItem } from '../../services/cartService';
import { formatMoney } from '../../lib/money';

interface Props {
  item: CartItem;
  isRemoving: boolean;
  isUpdating: boolean;
  /** Something else is in progress (loading, or a guest cart merging): removing waits. */
  isBusy: boolean;
  isMigrationPending: boolean;
  /** Signed in, so the line can be moved to the wishlist. */
  canMoveToWishlist: boolean;
  onRemove: () => void;
  onMoveToWishlist: () => void;
  onQuantityChange: (quantity: number) => void;
}

/** One line of the cart: the product, its quantity controls and its price. */
export default function CartLine({
  item, isRemoving, isUpdating, isBusy, isMigrationPending, canMoveToWishlist, onRemove, onMoveToWishlist, onQuantityChange,
}: Props) {
  return (
    <div
      className={`flex flex-col sm:flex-row gap-5 p-5 bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/20 relative group ${
        isRemoving ? 'opacity-50 pointer-events-none scale-[0.98]' : ''
      } transition-all duration-300 hover:border-primary-100 hover:shadow-xl`}
    >
      {/* Image */}
      <div className="w-full h-48 sm:w-32 sm:h-32 bg-neutral-50 rounded-2xl flex items-center justify-center overflow-hidden shrink-0 border border-neutral-100 relative">
        {item.image ? (
          <img src={item.image} alt={item.product_name} className="w-full h-full object-cover group-hover:scale-105 transition-transform duration-500" />
        ) : (
          <ShoppingBag className="w-8 h-8 text-neutral-300" />
        )}
      </div>

      {/* Info */}
      <div className="flex flex-1 flex-col justify-between py-1">
        <div className="flex justify-between items-start gap-4">
          <div className="min-w-0">
            <Link to={`${ROUTES.PRODUCTS}/${item.product_id}`} className="hover:text-primary-600 transition-colors">
              <h3 className="font-bold text-lg text-neutral-900 line-clamp-2 leading-tight">{item.product_name}</h3>
            </Link>
            {item.variant_name && (
              <p className="text-sm text-neutral-500 mt-2 flex items-center gap-1.5 font-medium">
                <Tag className="w-3.5 h-3.5" /> {item.variant_name}
              </p>
            )}
            {item.is_available === false && (
              <p className="text-xs font-semibold text-rose-600 mt-2 flex items-center gap-1.5 bg-rose-50 border border-rose-200 px-2.5 py-1 rounded-full w-fit">
                <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                {item.unavailable_reason || 'Product is no longer available'}
              </p>
            )}
            {canMoveToWishlist && (
              <button
                type="button"
                onClick={onMoveToWishlist}
                disabled={isRemoving || isBusy}
                className="mt-3 text-sm font-semibold text-primary-700 hover:underline disabled:opacity-40 disabled:pointer-events-none"
              >
                Move to wishlist
              </button>
            )}
          </div>

          <button
            onClick={onRemove}
            disabled={isRemoving || isBusy}
            className="p-2.5 text-neutral-400 hover:text-red-500 hover:bg-red-50 rounded-xl transition-all shrink-0 bg-neutral-50 sm:bg-transparent disabled:opacity-40 disabled:pointer-events-none"
            aria-label="Remove item"
          >
            <Trash2 className="w-4 h-4" />
          </button>
        </div>

        <div className="flex items-center justify-between mt-6 sm:mt-4">
          {/* Quantity controls */}
          <div className="flex items-center gap-3 bg-neutral-50 border border-neutral-200 rounded-xl p-1 shadow-inner">
            <button aria-label={`Decrease quantity of ${item.product_name}`}
              onClick={() => onQuantityChange(item.quantity - 1)}
              disabled={item.quantity <= 1 || isUpdating || isMigrationPending || item.is_available === false}
              className="p-1.5 text-neutral-600 hover:text-neutral-900 hover:bg-white hover:shadow-xs rounded-lg transition-all disabled:opacity-50 disabled:hover:bg-transparent"
            >
              <Minus className="w-4 h-4" />
            </button>
            <span className="w-6 text-center text-sm font-bold text-neutral-900 select-none">{item.quantity}</span>
            <button aria-label={`Increase quantity of ${item.product_name}`}
              onClick={() => onQuantityChange(item.quantity + 1)}
              disabled={isUpdating || item.is_available === false}
              className="p-1.5 text-neutral-600 hover:text-primary-600 hover:bg-white hover:shadow-xs rounded-lg transition-all disabled:opacity-50 disabled:hover:bg-transparent"
            >
              <Plus className="w-4 h-4" />
            </button>
          </div>

          {/* Price */}
          <div className="text-right">
            <p className="text-xl font-bold text-neutral-900 tracking-tight">
              {formatMoney(item.total)}
            </p>
            {item.price_changed && item.previous_price && (
              <p className="text-[11px] font-bold text-amber-700 bg-amber-50 border border-amber-200 px-2 py-0.5 rounded-full mt-1 inline-block">
                Was {formatMoney(item.previous_price)}
              </p>
            )}
            {item.quantity > 1 && (
              <p className="text-xs font-medium text-neutral-500 mt-0.5">
                {formatMoney(item.price)} each
              </p>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
