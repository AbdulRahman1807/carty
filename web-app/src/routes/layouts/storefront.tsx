import { Outlet, useLocation, useRouteLoaderData } from 'react-router';
import type { Route } from './+types/storefront';
import MainLayout from '../../layout/MainLayout';
import ComingSoon from '../../components/ComingSoon';
import DraftPreviewBar from '../../components/DraftPreviewBar';
import { DEFAULT_STOREFRONT_CONFIG } from '../../contexts/storefrontDefaults';
import { pageMeta } from '../../lib/seo';
import { siteFromMatches, type RootLoaderData } from '../../lib/site';
import { openWhileClosed } from '../../lib/storeAccess';

/**
 * Titles of the storefront pages that have no route module of their own (the policies), by
 * path: a layout's meta only sees matches up to itself, not the page inside it.
 */
const PAGE_TITLES: Record<string, string> = {
    '/terms': 'Terms of service',
    '/privacy': 'Privacy policy',
    '/refund-policy': 'Refund policy',
    '/shipping-policy': 'Shipping policy',
    '/contact': 'Contact us',
};

export const meta: Route.MetaFunction = ({ matches, location }) =>
    pageMeta(siteFromMatches(matches), { title: PAGE_TITLES[location.pathname], path: location.pathname });

/** The storefront's header, announcement bar and footer around every shopper-facing page. */
export default function StorefrontLayout() {
    const rootData = useRouteLoaderData('root') as RootLoaderData | undefined;
    const { pathname } = useLocation();
    // The server answers a closed store's shopper pages with "coming soon" (root.tsx); this covers
    // moving to one in the browser, e.g. from the sign-in page.
    if (rootData?.closed && !openWhileClosed(pathname)) {
        return <ComingSoon config={rootData.storefront?.storefront_config ?? DEFAULT_STOREFRONT_CONFIG} />;
    }
    return (
        <>
            {rootData?.draft && !rootData.closed && <DraftPreviewBar />}
            <MainLayout>
                <Outlet />
            </MainLayout>
        </>
    );
}
