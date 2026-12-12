import { useEffect } from 'react';
import { useQuery } from '@tanstack/react-query';
import { productService } from '../../services/productService';
import { getRecentlyViewed, recordRecentlyViewed, RECENTLY_VIEWED_LIMIT } from '../../utils/recentlyViewed';
import type { Product } from '../../types/product';
import ProductShelf from './ProductShelf';

/**
 * The products this shopper looked at before this one. The product being shown is recorded here
 * too, so it heads the list on the next page. It lives in the browser, so it appears after the page
 * loads (queries don't run while the page is server-rendered).
 */
export default function RecentlyViewed({ productId }: { productId: string }) {
  useEffect(() => {
    recordRecentlyViewed(productId);
  }, [productId]);

  const { data: products = [] } = useQuery({
    queryKey: ['recently-viewed', productId],
    queryFn: async (): Promise<Product[]> => {
      // The others, whether or not this one has been recorded yet (it would push the oldest out).
      const earlier = getRecentlyViewed().filter((id) => id !== productId).slice(0, RECENTLY_VIEWED_LIMIT - 1);
      if (earlier.length === 0) return [];
      try {
        const { data } = await productService.getProducts({ ids: earlier.join(','), per_page: RECENTLY_VIEWED_LIMIT });
        // Back in the order they were viewed; products no longer on sale aren't returned.
        const byId = new Map((data?.data ?? []).map((product) => [String(product.id), product]));
        return earlier.flatMap((id) => byId.get(id) ?? []);
      } catch {
        return [];
      }
    },
  });

  return <ProductShelf id="recently-viewed" title="Recently viewed" products={products} />;
}
