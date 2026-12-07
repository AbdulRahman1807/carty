import { redirect, useLoaderData } from 'react-router';
import type { Route } from './+types/product';
import ProductDetail from '../pages/ProductDetail';
import type { Product } from '../types/product';
import { apiGetOr, apiGetOrNotFound } from '../lib/api.server';
import type { ReviewsPage } from '../api/reviews';
import { privatePageMeta, breadcrumbJsonLd, pageMeta, plainText, pricesInPaise, productJsonLd, productShareImage } from '../lib/seo';
import { siteFromMatches } from '../lib/site';
import { getCategoryRoute, getProductRoute } from '../config/routes.constants';
import { paiseToDecimal } from '../lib/money';
import { activeVariants } from '../lib/productVariants';

/**
 * /products/:slug. The API also accepts an old slug or an id; those answer with a permanent
 * redirect to the product's current address, so there is one URL per product.
 */
export async function loader({ request, params }: Route.LoaderArgs) {
    const product = await apiGetOrNotFound<Product>(request, `/products/${encodeURIComponent(params.slug)}`);
    if (product.slug !== params.slug) {
        const url = new URL(request.url);
        throw redirect(`${getProductRoute(product.slug)}${url.search}`, 301);
    }
    // The first page of approved reviews is part of the page (and its rating is in the structured
    // data), so search engines see what shoppers see. If they can't load, for any reason, the
    // product page still shows without them.
    // The same goes for the related products: they are fetched together, and a failure leaves
    // the page without them.
    const [reviews, related] = await Promise.all([
        apiGetOr<ReviewsPage | null>(request, `/products/${product.id}/reviews`, null).catch(() => null),
        apiGetOr<Product[]>(request, `/products/${product.id}/related`, []).catch(() => [] as Product[]),
    ]);
    return { product, reviews, related };
}

export const meta: Route.MetaFunction = ({ data, matches }) => {
    const site = siteFromMatches(matches);
    if (!data) return privatePageMeta(site.storeName, 'Page not found');
    const { product } = data;
    const path = getProductRoute(product.slug);
    const crumbs = [{ name: 'Home', path: '/' }];
    if (product.category?.slug) crumbs.push({ name: product.category.name, path: getCategoryRoute(product.category.slug) });
    crumbs.push({ name: product.name, path });

    const prices = pricesInPaise(activeVariants(product.variants));
    const tags = pageMeta(site, {
        title: product.name,
        description: plainText(product.description) || `Buy ${product.name} at ${site.storeName}.`,
        path,
        image: productShareImage(product),
        type: 'product',
        jsonLd: [productJsonLd(product, site, path), breadcrumbJsonLd(site, crumbs)],
    });
    if (prices.length) {
        tags.push({ property: 'product:price:amount', content: paiseToDecimal(Math.min(...prices)) });
        tags.push({ property: 'product:price:currency', content: 'INR' });
    }
    return tags;
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function ProductRoute() {
    const { product, reviews, related } = useLoaderData<typeof loader>();
    // Keyed so moving between products starts fresh (selected variant, gallery position).
    return <ProductDetail key={product.id} product={product} reviews={reviews} related={related} />;
}
