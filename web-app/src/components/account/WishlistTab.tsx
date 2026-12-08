import { Heart } from 'lucide-react';
import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';
import type { Product } from '../../types/product';
import ProductCard from '../ProductCard';
import { OrderRowSkeleton } from '../ui/Skeleton';

/** The Wishlist tab: the products the customer saved. */
export default function WishlistTab({ products, loading }: { products: Product[]; loading: boolean }) {
  return (
    <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
      <div className="px-6 sm:px-8 py-8">
        {loading ? (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-6">
            {[0, 1, 2, 3].map((i) => (
              <OrderRowSkeleton key={i} />
            ))}
          </div>
        ) : products.length === 0 ? (
          <div className="text-center py-20 px-4">
            <div className="w-20 h-20 bg-pink-50 rounded-full flex items-center justify-center mx-auto mb-6 shadow-inner">
              <Heart className="w-10 h-10 text-pink-400" />
            </div>
            <h4 className="text-2xl font-display font-bold text-neutral-900 mb-3">
              No favorites yet
            </h4>
            <p className="text-neutral-500 mb-8 max-w-sm mx-auto font-medium">
              Your wishlist is empty. Discover items you love and add them here to save for later.
            </p>
            <Link to={ROUTES.PRODUCTS}>
              <button className="px-8 py-3.5 bg-gradient-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white font-bold rounded-2xl shadow-md transition-all">
                Explore Products
              </button>
            </Link>
          </div>
        ) : (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-6">
            {products.map((product) => (
              <ProductCard key={String(product.id)} product={product} />
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
