import { useCallback, useEffect, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { wishlistApi } from '../api/wishlist';
import type { Product } from '../types/product';
import { addWishlistListener, getWishlist } from '../utils/wishlist';

/** The customer's saved products for the account page: read each time the Wishlist tab opens (`isActive`). */
export function useWishlistProducts(isActive: boolean) {
  const [products, setProducts] = useState<Product[]>([]);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const { data } = await wishlistApi.list();
      setProducts(data ?? []);
    } catch {
      toast.error('Failed to load wishlist');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (isActive) load();
  }, [isActive, load]);

  useEffect(() => {
    if (!isActive) return;
    // A product un-hearted here leaves the grid at once; the list is read from the server only
    // when the tab opens.
    return addWishlistListener(() => {
      const saved = getWishlist();
      setProducts((current) => current.filter((product) => saved.has(String(product.id))));
    });
  }, [isActive]);

  return { products, loading };
}
