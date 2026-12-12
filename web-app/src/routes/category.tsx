import { data, useLoaderData } from 'react-router';
import type { Route } from './+types/category';
import Products from '../pages/Products';
import { activeCategories, listingBrands, listingProducts } from '../lib/listing.server';
import { canonicalListingPath, hasListingFilters, listingFilters } from '../lib/listing';
import { privatePageMeta, breadcrumbJsonLd, itemListJsonLd, pageMeta } from '../lib/seo';
import { siteFromMatches } from '../lib/site';
import { getCategoryRoute } from '../config/routes.constants';

/** /categories/:slug: one category's products (and its subcategories'), with search, sort and filters. */
export async function loader({ request, params, url }: Route.LoaderArgs) {
    const categories = await activeCategories(request);
    const category = categories.find((c) => c.slug === params.slug);
    if (!category) throw data('Not found', { status: 404 });
    const [products, brands] = await Promise.all([listingProducts(request, url, [category.slug]), listingBrands(request, url, [category.slug])]);
    return { products, categories, category, brands };
}

export const meta: Route.MetaFunction = ({ loaderData, matches, location }) => {
    if (!loaderData) return privatePageMeta(siteFromMatches(matches).storeName, 'Page not found');
    const site = siteFromMatches(matches);
    const { category, products } = loaderData;
    const path = getCategoryRoute(category.slug);
    return pageMeta(site, {
        title: category.name,
        description: `Shop ${category.name} at ${site.storeName}.`,
        path: canonicalListingPath(path, location.search),
        image: category.image?.url,
        noindex: Boolean(new URLSearchParams(location.search).get('search')) || hasListingFilters(listingFilters(new URLSearchParams(location.search))),
        jsonLd: [
            itemListJsonLd(site, category.name, path, products.data),
            breadcrumbJsonLd(site, [{ name: 'Home', path: '/' }, { name: category.name, path }]),
        ],
    });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function CategoryRoute() {
    const { products, categories, category, brands } = useLoaderData<typeof loader>();
    return <Products key={category.id} products={products} categories={categories} category={category} brands={brands} />;
}
