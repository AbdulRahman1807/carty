import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { ChevronLeft, ChevronRight } from 'lucide-react';
import { storefrontContentApi } from '../api/content';
import { ROUTES } from '../config/routes.constants';
import ProductCard from '../components/ProductCard';
import ResponsiveImage from '../components/ui/ResponsiveImage';

const PER_PAGE = 24;

/** /collections/:slug: a collection's description and its products, page by page. */
export default function CollectionPage() {
    const { slug = '' } = useParams();
    const [page, setPage] = useState(1);
    const { data, isLoading, isError } = useQuery({
        queryKey: ['collection', slug, page],
        queryFn: () => storefrontContentApi.getCollection(slug, page, PER_PAGE),
    });

    if (isLoading) {
        return (
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-12 grid grid-cols-2 xl:grid-cols-4 gap-6" aria-busy="true">
                {[...Array(8)].map((_, i) => <div key={i} className="aspect-square rounded-2xl bg-neutral-200 animate-pulse" />)}
            </div>
        );
    }

    if (isError || !data) {
        return (
            <div className="max-w-xl mx-auto px-4 py-24 text-center">
                <h1 className="text-2xl font-bold text-neutral-900">Collection not found</h1>
                <p className="text-neutral-600 mt-2">It may have ended or moved.</p>
                <Link to={ROUTES.PRODUCTS} className="inline-block mt-6 font-semibold text-primary-700 hover:text-primary-800">Browse all products</Link>
            </div>
        );
    }

    const { collection, data: products, meta } = data;

    return (
        <div className="bg-gray-50 min-h-screen">
            <header className="relative bg-neutral-900 text-white overflow-hidden">
                {collection.image && (
                    <ResponsiveImage image={collection.image} alt="" sizes="100vw" priority className="absolute inset-0 w-full h-full object-cover opacity-50" />
                )}
                <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-12 md:py-16">
                    <h1 className="text-3xl sm:text-4xl font-bold tracking-tight">{collection.name}</h1>
                    {collection.description && <p className="mt-3 max-w-2xl text-white/85 whitespace-pre-line">{collection.description}</p>}
                    <p className="mt-4 text-sm text-white/70">{meta.total_count} {meta.total_count === 1 ? 'product' : 'products'}</p>
                </div>
            </header>

            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-10">
                {products.length === 0 ? (
                    <p className="text-center text-neutral-600 py-16">Nothing in this collection right now. Check back soon.</p>
                ) : (
                    <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-4 sm:gap-6">
                        {products.map((product) => (
                            <ProductCard
                                key={product.id}
                                id={String(product.id)}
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

                {meta.total_pages > 1 && (
                    <nav className="mt-10 flex items-center justify-center gap-4" aria-label="Pages">
                        <button type="button" disabled={page <= 1} onClick={() => setPage((p) => p - 1)}
                            className="inline-flex items-center gap-1 px-4 py-2 rounded-lg border border-neutral-300 bg-white text-sm disabled:opacity-40">
                            <ChevronLeft className="w-4 h-4" /> Previous
                        </button>
                        <span className="text-sm text-neutral-600">Page {meta.current_page} of {meta.total_pages}</span>
                        <button type="button" disabled={page >= meta.total_pages} onClick={() => setPage((p) => p + 1)}
                            className="inline-flex items-center gap-1 px-4 py-2 rounded-lg border border-neutral-300 bg-white text-sm disabled:opacity-40">
                            Next <ChevronRight className="w-4 h-4" />
                        </button>
                    </nav>
                )}
            </div>
        </div>
    );
}
