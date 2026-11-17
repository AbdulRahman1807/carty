import type { Collection, Page } from '../api/content';
import type { Product } from '../types/product';
import ProductCard from '../components/ProductCard';
import ProductPager from '../components/ProductPager';
import ResponsiveImage from '../components/ui/ResponsiveImage';

interface CollectionPageProps {
    /** Loaded on the server by routes/collection.tsx. */
    collection: Collection;
    products: Page<Product>;
}

/** /collections/:slug: a collection's description and its products, page by page. */
export default function CollectionPage({ collection, products }: CollectionPageProps) {
    const { data: items, meta } = products;

    return (
        <div className="bg-gray-50 min-h-screen">
            <header className="relative bg-neutral-900 text-white overflow-hidden">
                {collection.image && (
                    <ResponsiveImage image={collection.image} alt="" sizes="100vw" priority className="absolute inset-0 w-full h-full object-cover opacity-50" />
                )}
                <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-12 md:py-16">
                    <h1 className="text-3xl sm:text-4xl font-bold tracking-tight text-white">{collection.name}</h1>
                    {collection.description && <p className="mt-3 max-w-2xl text-white/85 whitespace-pre-line">{collection.description}</p>}
                    <p className="mt-4 text-sm text-white/70">{meta.total_count} {meta.total_count === 1 ? 'product' : 'products'}</p>
                </div>
            </header>

            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-10">
                {items.length === 0 ? (
                    <p className="text-center text-neutral-600 py-16">Nothing in this collection right now. Check back soon.</p>
                ) : (
                    <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-4 sm:gap-6">
                        {items.map((product) => (
                            <ProductCard
                                key={product.id}
                                id={String(product.id)}
                                slug={product.slug}
                                variantId={product.variants?.[0]?.id}
                                name={product.name}
                                price={product.variants?.[0]?.price ?? 0}
                                stock={product.variants?.[0]?.stock ?? 0}
                                category={product.category?.name ?? ''}
                                images={product.images}
                                image={product.image_url}
                            />
                        ))}
                    </div>
                )}
                <ProductPager page={meta.current_page} totalPages={meta.total_pages} />
            </div>
        </div>
    );
}
