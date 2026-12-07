import { ShoppingCart, Heart, Minus, Plus } from 'lucide-react';
import { Link, useNavigate } from 'react-router';
import { useEffect, useState } from 'react';
import { useCart } from '../contexts/useCart';
import { useAuth } from '../contexts/useAuth';
import { toast } from 'react-toastify/unstyled';
import { addWishlistListener, getWishlist, toggleWishlistItem } from '../utils/wishlist';
import { getProductRoute, ROUTES } from '../config/routes.constants';
import ResponsiveImage from './ui/ResponsiveImage';
import { firstImage, thumbnailUrl } from '../utils/images';
import { formatMoney } from '../lib/money';
import { cardOffer } from '../lib/productVariants';
import MrpPrice from './products/MrpPrice';
import StarRating from './reviews/StarRating';
import type { Product } from '../types/product';
import { apiErrorMessage } from '../utils/apiError';

interface ProductCardProps {
  product: Pick<Product, 'id' | 'slug' | 'name' | 'price' | 'variants' | 'category' | 'images' | 'image_url' | 'reviews_count' | 'average_rating'>;
}

/**
 * A product in a grid. The price is the lowest a shopper can pay ("From" when sizes differ), it's
 * out of stock only when every size is, and a product with a single size can be added straight
 * from the card; one with several sends the shopper to its page to choose.
 */
export default function ProductCard({ product }: ProductCardProps) {
  const id = String(product.id);
  const { slug, name } = product;
  const category = product.category?.name;
  const { price, hasRange, inStock, quickAddVariant, mrp } = cardOffer(product);
  const variantId = quickAddVariant?.id;
  const navigate = useNavigate();
  const { isAuthenticated } = useAuth();

  const [isWishlisted, setIsWishlisted] = useState(false);
  const { addToCart, items, updateQuantity, removeFromCart } = useCart();
  const [isAdding, setIsAdding] = useState(false);
  const [isUpdatingQty, setIsUpdatingQty] = useState(false);
  const isOutOfStock = !inStock;

  useEffect(() => {
    if (!isAuthenticated) {
      setIsWishlisted(false);
      return;
    }

    setIsWishlisted(getWishlist().has(id));

    return addWishlistListener(() => {
      if (!isAuthenticated) {
        setIsWishlisted(false);
        return;
      }

      setIsWishlisted(getWishlist().has(id));
    });
  }, [id, isAuthenticated]);

  // Match by product_id AND variant_id (if provided) to avoid matching wrong variant
  const cartItem = items.find((item) => {
    const sameProduct = String(item.product_id) === String(id);
    if (!sameProduct) return false;
    if (variantId !== undefined && variantId !== null) {
      return String(item.product_variant_id) === String(variantId);
    }
    return true;
  });

  const handleAddToCart = async (e: React.MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (isAdding) return;

    try {
      setIsAdding(true);
      await addToCart(id, 1, variantId, {
        productName: name,
        price,
        image: thumbnailUrl(cardImage),
      });
      toast.success('Product successfully added to cart');
    } catch (error: unknown) {
      const rawMsg = apiErrorMessage(error, 'Failed to add to cart. Please try again.');
      const msg = (/only \d+ items? available/i.test(rawMsg) || /exceeds available stock/i.test(rawMsg))
        ? 'Limited stock available. The requested quantity exceeds currently available inventory.'
        : rawMsg;
      toast.error(msg);
    } finally {
      setIsAdding(false);
    }
  };

  const handleDecrease = async (e: React.MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (!cartItem || isUpdatingQty) return;

    try {
      setIsUpdatingQty(true);
      if (cartItem.quantity <= 1) {
        await removeFromCart(cartItem.id);
      } else {
        await updateQuantity(cartItem.id, cartItem.quantity - 1);
      }
    } catch {
      toast.error('Failed to update quantity.');
    } finally {
      setIsUpdatingQty(false);
    }
  };

  const handleIncrease = async (e: React.MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (!cartItem || isUpdatingQty) return;

    try {
      setIsUpdatingQty(true);
      await updateQuantity(cartItem.id, cartItem.quantity + 1);
    } catch {
      toast.error('Failed to update quantity.');
    } finally {
      setIsUpdatingQty(false);
    }
  };

  const handleWishlist = async (e: React.MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();

    if (!isAuthenticated) {
      toast.info('Please login to add favourites');
      navigate(ROUTES.LOGIN);
      return;
    }

    try {
      const nowLiked = await toggleWishlistItem(id);
      if (nowLiked) {
        toast.success('Added to wishlist');
      } else {
        toast.info('Removed from wishlist');
      }
    } catch {
      toast.error('Could not update your wishlist. Please try again.');
    }
  };

  const cardImage = firstImage(product.images) ?? firstImage([product.image_url]);

  return (
    <div className="group bg-white rounded-2xl shadow-sm border border-gray-100 overflow-hidden
                    hover:shadow-xl hover:border-gray-200 transition-all duration-300
                    hover:-translate-y-1
                    h-full flex flex-col">

      {/* ── IMAGE ── */}
      <div className="relative aspect-square bg-gray-50 overflow-hidden">
        <Link
          to={getProductRoute(slug)}
          className="absolute inset-0 block"
        >
          {/* Shown as soon as the browser has it: server-rendered images can finish loading before
              React attaches handlers, so visibility must not wait for onLoad. */}
          <ResponsiveImage
            image={cardImage}
            alt={name}
            sizes="(min-width: 1280px) 25vw, (min-width: 768px) 33vw, 50vw"
            className="w-full h-full object-cover group-hover:scale-105 transition-transform duration-500"
          />

          {isOutOfStock && (
            <div className="absolute inset-0 bg-white/35 backdrop-blur-[1px] pointer-events-none" />
          )}

          {/* Category badge */}
          <div className="absolute top-3 left-3 flex flex-col items-start gap-2">
            {category && (
              <span className="px-2.5 py-1 bg-white/90 backdrop-blur-sm text-[11px] font-bold text-indigo-700 rounded-full border border-indigo-100">
                {category}
              </span>
            )}
            {isOutOfStock && (
              <span className="px-2.5 py-1 bg-red-50/95 backdrop-blur-sm text-[11px] font-bold text-red-600 rounded-full border border-red-200">
                Out of Stock
              </span>
            )}
          </div>

          {/* Hover overlay */}
          <div className="absolute inset-0 bg-gradient-to-t from-indigo-900/50 via-transparent to-transparent
                        opacity-0 group-hover:opacity-100
                        transition-opacity duration-300
                        flex items-end justify-center pb-4">
            <span className="text-white text-xs font-bold tracking-wide uppercase">
              View Details
            </span>
          </div>
        </Link>

        {/* Like / Wishlist button */}
        <button
          onClick={handleWishlist}
          className="absolute top-3 right-3 z-10 p-2 bg-white/90 backdrop-blur-sm
                     rounded-full hover:bg-white transition-all duration-200
                     shadow-sm hover:shadow-md
                     opacity-100 sm:opacity-100
                     sm:scale-100
                     sm:group-hover:opacity-100
                     active:scale-90"
          aria-label="Toggle wishlist"
          aria-pressed={isWishlisted}
        >
          <Heart
            className={`w-4 h-4 transition-all duration-200 ${isWishlisted
              ? 'fill-red-500 text-red-500 scale-110'
              : 'text-gray-500'
              }`}
          />
        </button>
      </div>

      {/* ── CONTENT ── */}
      <div className="p-4 flex flex-col flex-grow">

        <Link to={getProductRoute(slug)} className="block mb-3">
          <h3 className="text-sm font-bold text-gray-900
                         hover:text-indigo-600 transition-colors
                         line-clamp-2 min-h-[2.6rem] leading-snug">
            {name}
          </h3>
          {!!product.reviews_count && Number(product.average_rating) > 0 && (
            <span className="mt-1.5 flex items-center gap-1.5 text-xs text-gray-500">
              <StarRating value={Number(product.average_rating)} size={13} />
              <span>({product.reviews_count})</span>
            </span>
          )}
        </Link>

        <div className="mt-auto flex flex-wrap items-center justify-between gap-x-3 gap-y-2">

          {/* Price */}
          <span className="flex flex-col">
            <span className="text-xl font-bold text-indigo-600 whitespace-nowrap">
              {hasRange && <span className="mr-1 text-xs font-semibold text-gray-500">From</span>}
              {formatMoney(price)}
            </span>
            <MrpPrice price={price} mrp={mrp} className="text-xs" />
          </span>

          {/* Add to Cart */}
          {isOutOfStock ? (
            <div className="px-3.5 py-2 text-xs font-bold text-red-600 bg-red-50 border border-red-200 rounded-xl whitespace-nowrap">
              Out of Stock
            </div>
          ) : cartItem ? (
            <div className="flex items-center rounded-xl overflow-hidden border border-indigo-200 bg-indigo-50">
              <button
                onClick={handleDecrease}
                disabled={isUpdatingQty}
                className="px-3 py-2 text-indigo-700 hover:bg-indigo-100 disabled:opacity-50"
              >
                <Minus className="w-3.5 h-3.5" />
              </button>
              <span className="min-w-8 text-center text-sm font-bold text-indigo-700">
                {cartItem.quantity}
              </span>
              <button
                onClick={handleIncrease}
                disabled={isUpdatingQty}
                className="px-3 py-2 text-indigo-700 hover:bg-indigo-100 disabled:opacity-50"
              >
                <Plus className="w-3.5 h-3.5" />
              </button>
            </div>
          ) : !quickAddVariant ? (
            <Link
              to={getProductRoute(slug)}
              className="px-3.5 py-2 text-xs font-bold text-indigo-700 bg-indigo-50 hover:bg-indigo-100
                         border border-indigo-200 rounded-xl whitespace-nowrap transition-colors"
            >
              Choose options
            </Link>
          ) : (
            <button
              onClick={handleAddToCart}
              disabled={isAdding}
              className="flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold
                         bg-indigo-600 hover:bg-indigo-500 text-white
                         rounded-xl transition-all duration-200
                         shadow-sm hover:shadow-indigo-200 hover:shadow-md
                         disabled:opacity-60 disabled:cursor-not-allowed
                         active:scale-95"
            >
              <ShoppingCart className="w-3.5 h-3.5" />
              {isAdding ? 'Adding…' : 'Add'}
            </button>
          )}
        </div>
      </div>
    </div>
  );
}