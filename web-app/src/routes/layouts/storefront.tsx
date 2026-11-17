import { Outlet } from 'react-router';
import type { Route } from './+types/storefront';
import MainLayout from '../../layout/MainLayout';
import { pageMeta } from '../../lib/seo';
import { siteFromMatches } from '../../lib/site';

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
    return (
        <MainLayout>
            <Outlet />
        </MainLayout>
    );
}
