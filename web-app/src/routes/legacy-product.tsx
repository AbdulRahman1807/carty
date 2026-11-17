import { redirect } from 'react-router';
import type { Route } from './+types/legacy-product';
import type { Product } from '../types/product';
import { apiGetOrNotFound } from '../lib/api.server';
import { getProductRoute } from '../config/routes.constants';

/** The old /product/<id> addresses: a permanent redirect to /products/<slug>. */
export async function loader({ request, params }: Route.LoaderArgs) {
    const product = await apiGetOrNotFound<Product>(request, `/products/${encodeURIComponent(params.id)}`);
    throw redirect(getProductRoute(product.slug), 301);
}

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function LegacyProductRoute() {
    return null;
}
