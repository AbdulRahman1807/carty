import { lazy, Suspense, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router';
import {
  ShoppingCart, Heart, ChevronLeft, ChevronRight,
  Minus, Plus, Shield, Truck, RotateCcw, ZoomIn
} from 'lucide-react';
import { Product, ProductVariant } from '../types/product';
import { useCart } from '../contexts/useCart';
import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import { toast } from 'react-toastify/unstyled';
import { addWishlistListener, getWishlist, toggleWishlistItem } from '../utils/wishlist';
import { getCategoryRoute, ROUTES } from '../config/routes.constants';
import { SafeHtml } from '../components/common/SafeHtml';
import ResponsiveImage from '../components/ui/ResponsiveImage';
import { ResponsiveImageData, thumbnailUrl, toImageData, zoomSlide } from '../utils/images';
import { formatMoney } from '../lib/money';
import { activeVariants, defaultVariant, optionValues, quantityWithin, variantAfterChoice, variantGrid } from '../lib/productVariants';
import { apiErrorMessage } from '../utils/apiError';
import ProductReviews from '../components/reviews/ProductReviews';
import DeliveryEstimate from '../components/products/DeliveryEstimate';
import MrpPrice from '../components/products/MrpPrice';
import StarRating from '../components/reviews/StarRating';
import type { ReviewsPage } from '../api/reviews';
import { freeShippingThreshold as freeShippingFrom, returnWindowDays as returnWindowFrom } from '../lib/policies';

const NO_IMAGE = 'https://placehold.co/600x600?text=No+Image';

// The full-screen photo viewer downloads only when a shopper opens it.
const ImageZoom = lazy(() => import('../components/products/ImageZoom'));
// The shelves of other products sit below the fold; their code (product cards) loads apart from the page's.
// Only for a sold-out size.
const NotifyMe = lazy(() => import('../components/products/NotifyMe'));

const ProductShelf = lazy(() => import('../components/products/ProductShelf'));
// Recently viewed is read from the browser's storage, so it only exists after the page loads.
const RecentlyViewed = lazy(() => import('../components/products/RecentlyViewed'));

interface ProductDetailProps {
  /** Loaded on the server by the product route (routes/product.tsx). */
  product: Product;
  /** The first page of approved reviews, loaded with the product; null if it couldn't be. */
  reviews: ReviewsPage | null;
  /** Other products on sale from the same category, loaded with the product. */
  related: Product[];
}

export default function ProductDetail({ product, reviews, related }: ProductDetailProps) {
  const id = String(product.id);
  const navigate = useNavigate();
  const { addToCart, isLoading: isCartLoading } = useCart();
  const { isAuthenticated } = useAuth();
  const { config: storefront } = useStorefront();
  const freeShippingThreshold = freeShippingFrom(storefront?.policies);
  const returnWindowDays = returnWindowFrom(storefront?.policies);

  const [chosenQuantity, setQuantity] = useState(1);
  const [currentImageIndex, setCurrentImageIndex] = useState(0);
  const [zoomOpen, setZoomOpen] = useState(false);
  const [selectedVariant, setSelectedVariant] = useState<ProductVariant | null>(() => defaultVariant(product.variants));
  // Never more than the chosen variant has in stock, also after switching to one with fewer.
  const quantity = quantityWithin(chosenQuantity, selectedVariant?.stock);
  const [isWishlisted, setIsWishlisted] = useState(false);
  const sizes = activeVariants(product.variants);
  // A product chosen by colour and size shows a row for each; otherwise the sizes are one list.
  const grid = variantGrid(product.variants, product.option_names);
  const chosen = optionValues(selectedVariant?.name);

  // The wishlist is loaded in the browser after sign-in, so it is read after mount and when it changes.
  useEffect(() => {
    const sync = () => setIsWishlisted(isAuthenticated ? getWishlist().has(id) : false);
    sync();
    return addWishlistListener(sync);
  }, [id, isAuthenticated]);

  const handleAddToCart = async () => {
    if (!product || !selectedVariant) return;

    try {
      await addToCart(product.id, quantity, selectedVariant.id, {
        productName: product.name,
        variantName: selectedVariant.name,
        price: selectedVariant.price,
        image: thumbnailUrl(images[0]),
      });
      toast.success('Product successfully added to cart');
    } catch (error: unknown) {
      const rawMsg = apiErrorMessage(error, 'Failed to add to cart. Please try again.');
      const msg = (/only \d+ items? available/i.test(rawMsg) || /exceeds available stock/i.test(rawMsg))
        ? 'Limited stock available. The requested quantity exceeds currently available inventory.'
        : rawMsg;
      toast.error(msg);
    }
  };

  const handleBuyNow = async () => {
    if (!product || !selectedVariant) return;
    try {
      await addToCart(product.id, quantity, selectedVariant.id, {
        productName: product.name,
        variantName: selectedVariant.name,
        price: selectedVariant.price,
        image: thumbnailUrl(images[0]),
      });
      navigate('/checkout');
    } catch (error: unknown) {
      const rawMsg = apiErrorMessage(error, 'Failed to add to cart. Please try again.');
      const msg = (/only \d+ items? available/i.test(rawMsg) || /exceeds available stock/i.test(rawMsg))
        ? 'Limited stock available. The requested quantity exceeds currently available inventory.'
        : rawMsg;
      toast.error(msg);
    }
  };

  const handleWishlist = async () => {
    if (!isAuthenticated) {
      toast.info('Please login to add favourites');
      navigate(ROUTES.LOGIN);
      return;
    }

    try {
      const nowLiked = await toggleWishlistItem(id);
      if (nowLiked) {
        toast.success('Added to wishlist ❤️');
      } else {
        toast.info('Removed from wishlist');
      }
    } catch {
      toast.error('Could not update your wishlist. Please try again.');
    }
  };

  const listed = (product.images ?? []).map(toImageData).filter((img): img is ResponsiveImageData => img !== null);
  const images: (ResponsiveImageData | null)[] = listed.length > 0 ? listed : [null];

  const specifications = (product.product_attributes ?? []).filter((spec) => spec.key && spec.value);

  const goNext = () => setCurrentImageIndex(prev => prev === images.length - 1 ? 0 : prev + 1);
  const goPrev = () => setCurrentImageIndex(prev => prev === 0 ? images.length - 1 : prev - 1);

  return (
    <div className="min-h-screen bg-gray-50">

      {/* ── Breadcrumb / Back Bar ── */}
      <div className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
        <div className="absolute -top-16 -right-16 w-72 h-72 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-6 lg:py-8">
          <nav aria-label="Breadcrumb" className="text-sm text-primary-300">
            <ol className="flex flex-wrap items-center gap-1.5">
              <li><Link to={ROUTES.HOME} className="hover:text-white transition-colors">Home</Link></li>
              <li aria-hidden="true">/</li>
              {product.category?.slug ? (
                <li><Link to={getCategoryRoute(product.category.slug)} className="hover:text-white transition-colors">{product.category.name}</Link></li>
              ) : (
                <li><Link to={ROUTES.PRODUCTS} className="hover:text-white transition-colors">Products</Link></li>
              )}
            </ol>
          </nav>
          <h1 className="text-xl sm:text-2xl font-bold mt-2 tracking-tight line-clamp-1 text-white">{product.name}</h1>
        </div>
      </div>

      {/* ── Main Content ── */}
      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-10">
        <div className="grid lg:grid-cols-12 gap-10 lg:gap-14">

          {/* ── LEFT: Image Gallery ── */}
          <div className="lg:col-span-7 flex flex-col lg:pr-4">
            <div className="relative aspect-square bg-white rounded-2xl overflow-hidden border border-gray-100 shadow-sm mb-4 group">
              <button
                onClick={handleWishlist}
                className={`absolute top-4 right-4 z-10 w-12 h-12 rounded-xl border-2 flex items-center justify-center backdrop-blur-sm shadow-sm transition-all active:scale-90 ${isWishlisted
                  ? 'border-red-300 bg-red-50/95 text-red-500'
                  : 'border-white/80 bg-white/90 text-gray-400 hover:text-indigo-500 hover:border-indigo-200'
                  }`}
                aria-label="Toggle wishlist"
              >
                <Heart
                  className={`w-5 h-5 transition-all duration-200 ${isWishlisted ? 'fill-red-500 text-red-500 scale-110' : ''
                    }`}
                />
              </button>

              {images[currentImageIndex] ? (
                <button
                  type="button"
                  onClick={() => setZoomOpen(true)}
                  className="block w-full h-full cursor-zoom-in focus:outline-none focus-visible:ring-4 focus-visible:ring-indigo-300"
                  aria-label={`Zoom in on ${product.name}${images.length > 1 ? `, image ${currentImageIndex + 1} of ${images.length}` : ''}`}
                >
                  <ResponsiveImage
                    key={currentImageIndex}
                    image={images[currentImageIndex]}
                    alt={product.name}
                    sizes="(min-width: 1024px) 58vw, 100vw"
                    priority={currentImageIndex === 0}
                    placeholder={NO_IMAGE}
                    className="w-full h-full object-cover transition-all duration-300"
                  />
                  <span aria-hidden="true" className="absolute bottom-3 left-3 flex items-center gap-1.5 px-2.5 py-1 bg-black/50 backdrop-blur-sm rounded-full text-white text-xs font-medium">
                    <ZoomIn className="w-3.5 h-3.5" /> Zoom
                  </span>
                </button>
              ) : (
                <ResponsiveImage
                  image={null}
                  alt={product.name}
                  sizes="(min-width: 1024px) 58vw, 100vw"
                  placeholder={NO_IMAGE}
                  className="w-full h-full object-cover"
                />
              )}

              {images.length > 1 && (
                <>
                  <button
                    onClick={goPrev}
                    className="absolute left-3 top-1/2 -translate-y-1/2 bg-white/90 backdrop-blur-sm hover:bg-white rounded-full w-10 h-10 flex items-center justify-center shadow-md opacity-0 group-hover:opacity-100 transition-all border border-gray-100"
                  >
                    <ChevronLeft className="w-5 h-5 text-gray-700" />
                  </button>
                  <button
                    onClick={goNext}
                    className="absolute right-3 top-1/2 -translate-y-1/2 bg-white/90 backdrop-blur-sm hover:bg-white rounded-full w-10 h-10 flex items-center justify-center shadow-md opacity-0 group-hover:opacity-100 transition-all border border-gray-100"
                  >
                    <ChevronRight className="w-5 h-5 text-gray-700" />
                  </button>
                </>
              )}

              {/* Image counter */}
              {images.length > 1 && (
                <div className="absolute bottom-3 right-3 px-2.5 py-1 bg-black/50 backdrop-blur-sm rounded-full text-white text-xs font-medium">
                  {currentImageIndex + 1} / {images.length}
                </div>
              )}
            </div>

            {/* Thumbnails */}
            {images.length > 1 && (
              <div className="flex gap-2 overflow-x-auto pb-1">
                {images.map((img, index) => (
                  <button
                    key={img?.id ?? img?.url ?? index}
                    onClick={() => setCurrentImageIndex(index)}
                    className={`flex-shrink-0 w-16 h-16 rounded-xl overflow-hidden border-2 transition-all ${currentImageIndex === index
                      ? 'border-indigo-500 shadow-md shadow-indigo-100'
                      : 'border-gray-200 hover:border-indigo-300'
                      }`}
                  >
                    <img
                      src={thumbnailUrl(img) ?? NO_IMAGE}
                      alt={`${product.name}, image ${index + 1}`}
                      loading="lazy"
                      decoding="async"
                      className="w-full h-full object-cover"
                    />
                  </button>
                ))}
              </div>
            )}
          </div>

          {/* ── RIGHT: Details ── */}
          <div className="lg:col-span-5 flex flex-col">

            {/* Category badge */}
            {product.category && (
              <span className="inline-block px-3 py-1 bg-indigo-50 border border-indigo-100 text-indigo-700 text-xs font-bold rounded-full mb-4 self-start">
                {product.category.name}
              </span>
            )}

            <h2 className="text-2xl sm:text-3xl lg:text-4xl font-bold text-gray-900 tracking-tight mb-3">
              {product.name}
            </h2>

            {!!product.reviews_count && Number(product.average_rating) > 0 && (
              <a href="#reviews" className="mb-4 inline-flex items-center gap-2 self-start text-sm text-gray-600 hover:text-indigo-600">
                <StarRating value={Number(product.average_rating)} />
                <span className="font-semibold">{Number(product.average_rating).toFixed(1)}</span>
                <span>({product.reviews_count} {product.reviews_count === 1 ? 'review' : 'reviews'})</span>
              </a>
            )}

            {/* Price */}
            <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1 mb-5">
              <span className="text-2xl sm:text-3xl font-bold text-indigo-600">
                {selectedVariant ? formatMoney(selectedVariant.price) : 'Unavailable'}
              </span>
              {selectedVariant && <MrpPrice price={selectedVariant.price} mrp={selectedVariant.mrp} className="text-sm" />}
              {selectedVariant && selectedVariant.stock <= 5 && selectedVariant.stock > 0 && (
                <span className="text-xs text-amber-600 font-bold px-2 py-0.5 bg-amber-50 border border-amber-200 rounded-full">
                  Limited stock available — order soon!
                </span>
              )}
              {selectedVariant && selectedVariant.stock === 0 && (
                <span className="text-xs text-red-600 font-bold px-2 py-0.5 bg-red-50 border border-red-200 rounded-full">
                  Out of Stock
                </span>
              )}
            </div>

            {/* Variants: a row of choices for each option name, e.g. Colour then Size */}
            {grid && (
              <div className="mb-6 space-y-4">
                {([0, 1] as const).map((row) => (
                  <div key={grid.names[row]} role="group" aria-label={grid.names[row]}>
                    <p className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-3">
                      {grid.names[row]}
                      <span className="ml-2 normal-case tracking-normal font-semibold text-gray-700">{chosen[row]}</span>
                    </p>
                    <div className="flex gap-2 flex-wrap">
                      {grid.rows[row].map((choice) => {
                        const isSelected = chosen[row]?.toLowerCase() === choice.toLowerCase();
                        // A colour is out when none of its sizes is in stock; a size, when the chosen colour
                        // doesn't come in it. A size the colour has but is sold out stays pickable (struck
                        // through), to ask to be emailed when it is back.
                        const unavailable = row === 0
                          ? variantAfterChoice(grid, 0, choice, selectedVariant) === null
                          : !grid.find(chosen[0] ?? '', choice);
                        const soldOut = row === 1 && !unavailable && (grid.find(chosen[0] ?? '', choice)?.stock ?? 0) === 0;
                        return (
                          <button
                            key={choice}
                            type="button"
                            aria-pressed={isSelected}
                            disabled={unavailable}
                            onClick={() => {
                              const next = variantAfterChoice(grid, row, choice, selectedVariant);
                              if (next) setSelectedVariant(next);
                            }}
                            className={`px-4 py-2 rounded-xl border text-sm font-semibold transition-all ${isSelected
                              ? 'border-indigo-500 bg-indigo-50 text-indigo-700 shadow-sm'
                              : unavailable
                                ? 'border-gray-200 text-gray-300 line-through cursor-not-allowed'
                                : soldOut
                                  ? 'border-gray-200 text-gray-400 line-through hover:border-gray-300'
                                : 'border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                              }`}
                          >
                            {choice}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                ))}
              </div>
            )}

            {!grid && sizes.length > 0 && (
              <div className="mb-6">
                <p className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-3">Options</p>
                <div className="flex gap-2 flex-wrap">
                  {sizes.map((variant) => {
                    const isSelected = selectedVariant?.id === variant.id;
                    const isOOS = variant.stock === 0;
                    return (
                      <button
                        key={variant.id}
                        onClick={() => setSelectedVariant(variant)}
                        className={`px-4 py-2 rounded-xl border text-sm font-semibold transition-all ${isSelected
                          ? 'border-indigo-500 bg-indigo-50 text-indigo-700 shadow-sm'
                          : isOOS
                            // Still pickable: a sold-out size offers "Email me when it's back".
                            ? 'border-gray-200 text-gray-400 hover:border-gray-300'
                            : 'border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                          }`}
                      >
                        {variant.name}
                        {isOOS && <span className="ml-1 text-xs">(OOS)</span>}
                      </button>
                    );
                  })}
                </div>
              </div>
            )}

            {/* Description */}
            {product.description && (
              <SafeHtml
                html={product.description}
                className="prose prose-sm text-gray-500 mb-6 max-w-none"
              />
            )}

            {/* Action Buttons */}
            <div className="mb-8">
              <p className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-3">Quantity & Actions</p>
              <div className="flex flex-col sm:flex-row gap-3 sm:items-center">
                <div className="flex items-center bg-white border border-gray-200 rounded-2xl overflow-hidden shadow-sm">
                  <button
                    type="button"
                    aria-label="Decrease quantity"
                    onClick={() => setQuantity(Math.max(1, quantity - 1))}
                    disabled={quantity <= 1}
                    className="w-11 h-11 flex items-center justify-center text-gray-500 hover:text-indigo-600 hover:bg-indigo-50 transition-colors disabled:opacity-30 disabled:cursor-not-allowed"
                  >
                    <Minus className="w-3.5 h-3.5" />
                  </button>
                  <span className="w-12 text-center text-sm font-bold text-gray-800">{quantity}</span>
                  <button
                    type="button"
                    aria-label="Increase quantity"
                    onClick={() => setQuantity(quantityWithin(quantity + 1, selectedVariant?.stock))}
                    disabled={quantity >= (selectedVariant?.stock ?? 0)}
                    className="w-11 h-11 flex items-center justify-center text-gray-500 hover:text-indigo-600 hover:bg-indigo-50 transition-colors disabled:opacity-30 disabled:cursor-not-allowed"
                  >
                    <Plus className="w-3.5 h-3.5" />
                  </button>
                </div>

                <div className="flex flex-1 flex-col sm:flex-row gap-3">
                  <button
                    onClick={handleAddToCart}
                    disabled={isCartLoading || !selectedVariant || selectedVariant.stock === 0}
                    className="flex-1 h-12 flex items-center justify-center gap-2 text-sm font-bold
                               bg-indigo-600 hover:bg-indigo-500 text-white rounded-2xl
                               transition-all shadow-sm hover:shadow-indigo-200 hover:shadow-md
                               disabled:opacity-50 disabled:cursor-not-allowed active:scale-[0.98]"
                  >
                    {isCartLoading ? (
                      <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
                      </svg>
                    ) : (
                      <ShoppingCart className="w-4 h-4" />
                    )}
                    {isCartLoading ? 'Adding…' : 'Add to Cart'}
                  </button>

                  <button
                    onClick={handleBuyNow}
                    disabled={isCartLoading || !selectedVariant || selectedVariant.stock === 0}
                    className="sm:min-w-[150px] h-12 px-6 flex items-center justify-center gap-2 text-sm font-bold
                               bg-white border border-indigo-200 text-indigo-700 hover:border-indigo-300 hover:bg-indigo-50
                               rounded-2xl transition-all shadow-sm disabled:opacity-50 disabled:cursor-not-allowed"
                  >
                    Buy Now
                  </button>
                </div>
              </div>
            </div>

            {selectedVariant && selectedVariant.id !== undefined && selectedVariant.stock === 0 && (
              <Suspense fallback={null}>
                <NotifyMe key={selectedVariant.id} productId={product.id} variantId={selectedVariant.id} />
              </Suspense>
            )}

            <DeliveryEstimate />

            {/* Trust badges */}
            {/* Free delivery and returns only when the store offers them (lib/policies). */}
            <div className="grid grid-cols-3 gap-3 border-t border-gray-100 pt-6">
              {[
                freeShippingThreshold !== null && { icon: Truck, label: 'Free Delivery', sub: `On orders over ${formatMoney(freeShippingThreshold)}`, color: 'text-indigo-500 bg-indigo-50' },
                { icon: Shield, label: 'Secure Payment', sub: '100% protected', color: 'text-emerald-500 bg-emerald-50' },
                returnWindowDays !== null && { icon: RotateCcw, label: 'Easy Returns', sub: `${returnWindowDays}-day policy`, color: 'text-amber-500 bg-amber-50' },
              ].filter((b) => b !== false).map((b, i) => (
                <div key={i} className="flex flex-col items-center text-center gap-1.5">
                  <div className={`w-9 h-9 rounded-xl flex items-center justify-center ${b.color}`}>
                    <b.icon className="w-4 h-4" />
                  </div>
                  <p className="text-xs font-bold text-gray-700">{b.label}</p>
                  <p className="text-[10px] text-gray-400">{b.sub}</p>
                </div>
              ))}
            </div>
          </div>
        </div>

        {specifications.length > 0 && (
          <section aria-labelledby="specifications-heading" className="mt-14 max-w-3xl">
            <h2 id="specifications-heading" className="text-xl font-bold text-gray-900 mb-4">Specifications</h2>
            <dl className="divide-y divide-gray-100 rounded-2xl border border-gray-100 bg-white shadow-sm">
              {specifications.map((spec) => (
                <div key={spec.id ?? spec.key} className="grid grid-cols-[minmax(0,2fr)_minmax(0,3fr)] gap-4 px-5 py-3 text-sm">
                  <dt className="font-semibold text-gray-600">{spec.key}</dt>
                  <dd className="text-gray-900 break-words">{spec.value}</dd>
                </div>
              ))}
            </dl>
          </section>
        )}

        <ProductReviews productId={product.id} initial={reviews} />

        <Suspense fallback={null}>
          <ProductShelf id="related" title="You may also like" products={related} />
        </Suspense>
        <Suspense fallback={null}>
          <RecentlyViewed productId={id} />
        </Suspense>

        {zoomOpen && listed.length > 0 && (
          <Suspense fallback={null}>
            <ImageZoom
              slides={listed.map((image, index) => zoomSlide(image, `${product.name}, image ${index + 1}`))}
              index={currentImageIndex}
              onClose={() => setZoomOpen(false)}
              onIndexChange={setCurrentImageIndex}
            />
          </Suspense>
        )}
      </div>
    </div>
  );
}