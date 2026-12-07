import { useEffect, useState } from 'react';
import { productService } from '../../services/productService';
import { getRecentlyViewed, recordRecentlyViewed, RECENTLY_VIEWED_LIMIT } from '../../utils/recentlyViewed';
import type { Product } from '../../types/product';
import ProductShelf from './ProductShelf';

/**
 * The products this shopper looked at before this one. The product being shown is recorded here
 * too, after the others are read, so it heads the list on the next page. It lives in the browser,
 * so it appears after the page loads.
 */
export default function RecentlyViewed({ productId }: { productId: string }) {
  const [products, setProducts] = useState<Product[]>([]);

  useEffect(() => {
    const earlier = getRecentlyViewed().filter((id) => id !== productId);
    recordRecentlyViewed(productId);
    if (earlier.length === 0) {
      setProducts([]);
      return;
    }

    let cancelled = false;
    productService
      .getProducts({ ids: earlier.join(','), per_page: RECENTLY_VIEWED_LIMIT })
      .then(({ data }) => {
        if (cancelled) return;
        // Back in the order they were viewed; products no longer on sale aren't returned.
        const byId = new Map((data?.data ?? []).map((product) => [String(product.id), product]));
        setProducts(earlier.flatMap((id) => byId.get(id) ?? []));
      })
      .catch(() => undefined);
    return () => {
      cancelled = true;
    };
  }, [productId]);

  return <ProductShelf id="recently-viewed" title="Recently viewed" products={products} />;
}
