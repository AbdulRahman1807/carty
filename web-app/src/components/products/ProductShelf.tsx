import ProductCard from '../ProductCard';
import type { Product } from '../../types/product';

interface ProductShelfProps {
  id: string;
  title: string;
  products: Product[];
}

/** A titled grid of product cards under a product page ("You may also like"); nothing when empty. */
export default function ProductShelf({ id, title, products }: ProductShelfProps) {
  if (products.length === 0) return null;

  return (
    <section aria-labelledby={`${id}-heading`} className="mt-14">
      <h2 id={`${id}-heading`} className="text-xl font-bold text-gray-900 mb-4">{title}</h2>
      <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-4 sm:gap-6">
        {products.map((product) => (
          <ProductCard key={product.id} product={product} />
        ))}
      </div>
    </section>
  );
}
