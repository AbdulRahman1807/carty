// web-app/src/components/chat/ChatProductCard.tsx
import React, { useState } from 'react';
import { useNavigate } from 'react-router';
import { ShoppingCart, Check, ArrowRight, Package, AlertCircle } from 'lucide-react';
import { ChatProductRecommendation, ChatProductVariant } from '../../types/chat';
import { useCart } from '../../contexts/useCart';
import { getProductRoute } from '../../config/routes.constants';
import { toast } from 'react-toastify/unstyled';
import { stripHtml } from '../../lib/sanitizeHtml';
import ResponsiveImage from '../ui/ResponsiveImage';
import { firstImage, thumbnailUrl } from '../../utils/images';
import { formatPaise } from '../../lib/money';
import { pricesInPaise } from '../../lib/seo';
import { apiErrorMessage } from '../../utils/apiError';

interface ChatProductCardProps {
  product: ChatProductRecommendation;
  onNavigate?: () => void;
}

export const ChatProductCard: React.FC<ChatProductCardProps> = ({
  product,
  onNavigate
}) => {
  const navigate = useNavigate();
  const { addToCart } = useCart();
  const [isAdding, setIsAdding] = useState(false);
  const [justAdded, setJustAdded] = useState(false);

  const variants: ChatProductVariant[] = Array.isArray(product.variants) ? product.variants : [];
  const activeVariants = variants.filter((v) => v.is_active !== false);

  // Authoritative inventory and variant calculation
  const totalStock = activeVariants.reduce((sum, v) => sum + (Number(v.stock) || 0), 0);
  const isOutOfStock = activeVariants.length === 0 || totalStock <= 0;

  // Determine pricing from authoritative variant records
  const prices = pricesInPaise(activeVariants).filter((p) => p >= 0);

  const minPrice = prices.length > 0 ? Math.min(...prices) : 0;
  const maxPrice = prices.length > 0 ? Math.max(...prices) : 0;
  const isPriceRange = prices.length > 1 && minPrice !== maxPrice;

  const cardImage = firstImage(product.images);
  const imageUrl = thumbnailUrl(cardImage) ?? '';

  const handleCardClick = () => {
    if (product.id) {
      if (onNavigate) onNavigate();
      navigate(product.slug ? getProductRoute(product.slug) : `/product/${encodeURIComponent(String(product.id))}`);
    }
  };

  const handleAddToCart = async (e: React.MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();

    if (isAdding || isOutOfStock) return;

    // Direct add-to-cart is only allowed when exactly 1 active in-stock variant exists
    if (activeVariants.length === 1) {
      const singleVariant = activeVariants[0];
      try {
        setIsAdding(true);
        await addToCart(
          product.id,
          1,
          singleVariant.id,
          {
            productName: product.name,
            variantName: singleVariant.name,
            price: singleVariant.price,
            image: imageUrl
          }
        );
        setJustAdded(true);
        toast.success(`Added ${product.name} to cart`);
        setTimeout(() => setJustAdded(false), 2500);
      } catch (err: unknown) {
        toast.error(apiErrorMessage(err, 'Failed to add item to cart'));
      } finally {
        setIsAdding(false);
      }
    } else {
      // Multiple variants require the shopper to select their variant explicitly
      handleCardClick();
    }
  };

  return (
    <div
      onClick={handleCardClick}
      className="group relative flex flex-col bg-white border border-neutral-200/90 rounded-xl overflow-hidden hover:border-primary-400 hover:shadow-md transition-all duration-200 cursor-pointer text-left"
    >
      {/* Product Image & Badges */}
      <div className="relative aspect-4/3 w-full bg-neutral-100 overflow-hidden flex items-center justify-center">
        {imageUrl ? (
          <ResponsiveImage
            image={cardImage}
            alt={product.name}
            sizes="240px"
            className="w-full h-full object-cover object-center group-hover:scale-105 transition-transform duration-300"
          />
        ) : (
          <div className="flex flex-col items-center justify-center text-neutral-400 gap-1">
            <Package className="w-8 h-8 stroke-1" />
            <span className="text-[11px]">No image</span>
          </div>
        )}

        {/* Category tag */}
        {product.category?.name && (
          <span className="absolute top-2 left-2 bg-neutral-900/70 backdrop-blur-xs text-white text-[10px] font-medium px-2 py-0.5 rounded-full">
            {product.category.name}
          </span>
        )}

        {/* Stock status badge */}
        {isOutOfStock && (
          <span className="absolute top-2 right-2 bg-error-600/90 backdrop-blur-xs text-white text-[10px] font-medium px-2 py-0.5 rounded-full flex items-center gap-1">
            <AlertCircle className="w-3 h-3" />
            Out of Stock
          </span>
        )}
      </div>

      {/* Product Details */}
      <div className="p-3 flex flex-col flex-1 justify-between gap-2">
        <div>
          <h4 className="text-xs font-semibold text-neutral-900 line-clamp-1 group-hover:text-primary-600 transition-colors">
            <button type="button" onClick={(event) => { event.stopPropagation(); handleCardClick(); }} className="block w-full truncate text-left">
              {product.name}
            </button>
          </h4>
          {product.description && (
            <p className="text-[11px] text-neutral-500 line-clamp-2 mt-0.5">
              {stripHtml(product.description)}
            </p>
          )}
        </div>

        {/* Price & Action Row */}
        <div className="pt-2 border-t border-neutral-100 flex items-center justify-between gap-2">
          <div className="flex flex-col">
            <span className="text-[10px] text-neutral-400 font-medium">Price</span>
            <span className="text-xs font-bold text-neutral-900">
              {isPriceRange ? `From ${formatPaise(minPrice)}` : formatPaise(minPrice)}
            </span>
          </div>

          {/* Action button: Direct add-to-cart for single variant, otherwise View Details/Select Options */}
          {isOutOfStock ? (
            <button
              disabled
              className="px-2.5 py-1 text-[11px] font-medium text-neutral-400 bg-neutral-100 rounded-lg cursor-not-allowed"
            >
              Unavailable
            </button>
          ) : activeVariants.length === 1 ? (
            <button
              type="button"
              onClick={handleAddToCart}
              disabled={isAdding}
              aria-label={`Add ${product.name} to cart`}
              className={`px-2.5 py-1 text-[11px] font-medium rounded-lg flex items-center gap-1 transition-all ${
                justAdded
                  ? 'bg-success-600 text-white'
                  : 'bg-primary-600 hover:bg-primary-700 active:scale-95 text-white'
              } disabled:opacity-50`}
            >
              {isAdding ? (
                <span className="w-3 h-3 border-2 border-white border-t-transparent rounded-full animate-spin" />
              ) : justAdded ? (
                <>
                  <Check className="w-3 h-3" />
                  Added
                </>
              ) : (
                <>
                  <ShoppingCart className="w-3 h-3" />
                  Add
                </>
              )}
            </button>
          ) : (
            <button
              type="button"
              onClick={handleCardClick}
              aria-label={`View options for ${product.name}`}
              className="px-2.5 py-1 text-[11px] font-medium text-primary-700 bg-primary-50 hover:bg-primary-100 rounded-lg flex items-center gap-1 transition-colors"
            >
              Options
              <ArrowRight className="w-3 h-3" />
            </button>
          )}
        </div>
      </div>
    </div>
  );
};
