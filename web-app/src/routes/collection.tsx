import { useLoaderData } from 'react-router';
import type { Route } from './+types/collection';
import CollectionPage from '../pages/CollectionPage';
import type { Collection, Page } from '../api/content';
import type { Product } from '../types/product';
import { apiGetOrNotFound } from '../lib/api.server';
import { canonicalListingPath, LISTING_PAGE_SIZE, pageNumber } from '../lib/listing';
import { privatePageMeta, breadcrumbJsonLd, itemListJsonLd, pageMeta, plainText } from '../lib/seo';
import { siteFromMatches } from '../lib/site';

/** /collections/:slug: a collection's page, with ?page=N for the next products. */
export async function loader({ request, params }: Route.LoaderArgs) {
    const result = await apiGetOrNotFound<Page<Product> & { collection: Collection }>(
        request,
        `/collections/${encodeURIComponent(params.slug)}`,
        { page: pageNumber(new URL(request.url)), per_page: LISTING_PAGE_SIZE }
    );
    return { collection: result.collection, products: { data: result.data, meta: result.meta } };
}

export const meta: Route.MetaFunction = ({ data: loaderData, matches, location }) => {
    if (!loaderData) return privatePageMeta(siteFromMatches(matches).storeName, 'Page not found');
    const site = siteFromMatches(matches);
    const { collection, products } = loaderData;
    const path = `/collections/${collection.slug}`;
    return pageMeta(site, {
        title: collection.name,
        description: plainText(collection.description) || `Shop the ${collection.name} collection at ${site.storeName}.`,
        path: canonicalListingPath(path, location.search),
        image: collection.image?.url,
        jsonLd: [
            itemListJsonLd(site, collection.name, path, products.data),
            breadcrumbJsonLd(site, [{ name: 'Home', path: '/' }, { name: collection.name, path }]),
        ],
    });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function CollectionRoute() {
    const { collection, products } = useLoaderData<typeof loader>();
    return <CollectionPage collection={collection} products={products} />;
}
