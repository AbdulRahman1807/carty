import { useLoaderData } from 'react-router';
import type { Route } from './+types/products';
import Products from '../pages/Products';
import { activeCategories, listingBrands, listingProducts } from '../lib/listing.server';
import { canonicalListingPath, hasListingFilters, listingFilters } from '../lib/listing';
import { pageMeta } from '../lib/seo';
import { siteFromMatches } from '../lib/site';

/** /products: every product, with optional search, sort, filters and several categories (?categories=a,b). */
export async function loader({ request }: Route.LoaderArgs) {
    const categorySlugs = (new URL(request.url).searchParams.get('categories') ?? '').split(',').filter(Boolean);
    const [products, categories, brands] = await Promise.all([listingProducts(request, categorySlugs), activeCategories(request), listingBrands(request, categorySlugs)]);
    return { products, categories, brands };
}

export const meta: Route.MetaFunction = ({ matches, location }) => {
    const site = siteFromMatches(matches);
    const params = new URLSearchParams(location.search);
    const search = params.get('search');
    // Search results, filtered lists and combinations of categories are thin variations of other pages.
    const variation = Boolean(search) || hasListingFilters(listingFilters(params)) || (params.get('categories') ?? '').includes(',');
    return pageMeta(site, {
        title: search ? `Search results for “${search}”` : 'All products',
        description: `Shop all products at ${site.storeName}.`,
        path: canonicalListingPath(location.pathname, location.search),
        noindex: variation,
    });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function ProductsRoute() {
    const { products, categories, brands } = useLoaderData<typeof loader>();
    return <Products products={products} categories={categories} brands={brands} />;
}
