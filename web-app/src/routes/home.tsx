import { useLoaderData } from 'react-router';
import type { Route } from './+types/home';
import Home from '../pages/Home';
import type { StorefrontHome } from '../api/content';
import { apiGetOr } from '../lib/api.server';
import { pageMeta, storeJsonLd } from '../lib/seo';
import { rootDataFrom, siteInfo } from '../lib/site';

export async function loader({ request }: Route.LoaderArgs) {
    // A draft store's homepage isn't public: it renders with the plain welcome.
    const home = await apiGetOr<StorefrontHome>(request, '/storefront/home', { banners: [], sections: [] });
    return { home };
}

export const meta: Route.MetaFunction = ({ matches }) => {
    const rootData = rootDataFrom(matches);
    const site = siteInfo(rootData);
    const config = rootData?.storefront?.storefront_config;
    return pageMeta(site, {
        fullTitle: config?.tagline ? `${site.storeName} | ${config.tagline}` : site.storeName,
        path: '/',
        jsonLd: storeJsonLd(site, { email: config?.contact?.email, phone: config?.contact?.phone }),
    });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function HomeRoute() {
    const { home } = useLoaderData<typeof loader>();
    return <Home home={home} />;
}
