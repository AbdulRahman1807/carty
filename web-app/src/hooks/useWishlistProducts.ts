import { useEffect } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { wishlistApi } from '../api/wishlist';
import type { Product } from '../types/product';
import { addWishlistListener, getWishlist } from '../utils/wishlist';

const WISHLIST_KEY = ['account', 'wishlist'];

/** The customer's saved products for the account page: read each time the Wishlist tab opens (`isActive`). */
export function useWishlistProducts(isActive: boolean) {
  const queryClient = useQueryClient();
  const { data: products = [], isFetching: loading } = useQuery({
    queryKey: WISHLIST_KEY,
    queryFn: async () => (await wishlistApi.list()).data ?? [],
    enabled: isActive,
    meta: { errorMessage: 'Failed to load wishlist', alwaysErrorMessage: true },
  });

  useEffect(() => {
    if (!isActive) return;
    // A product un-hearted here leaves the grid at once; the list is read from the server only
    // when the tab opens.
    return addWishlistListener(() => {
      const saved = getWishlist();
      queryClient.setQueryData<Product[]>(WISHLIST_KEY, (current) => current?.filter((product) => saved.has(String(product.id))));
    });
  }, [isActive, queryClient]);

  return { products, loading };
}
