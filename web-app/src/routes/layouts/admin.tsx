import { Outlet, useMatches } from 'react-router';
import type { Route } from './+types/admin';
import PageSpinner from '../../components/ui/PageSpinner';
import ProtectedRoute from '../../components/auth/ProtectedRoute';
import AdminLayout from '../../layout/AdminLayout';
import { privatePageMeta } from '../../lib/seo';
import { siteFromMatches } from '../../lib/site';

/**
 * The admin panel: an app for the store team that renders in the browser only (nothing here is
 * for search engines), behind sign-in. Settings is for owners; the rest for owners and staff.
 */
export async function clientLoader() {
    return null;
}
clientLoader.hydrate = true as const;

export function HydrateFallback() {
    return <PageSpinner />;
}

/** Page titles by path (a layout's meta can't see the page inside it). */
const TITLES: Record<string, string> = {
    '/admin/dashboard': 'Dashboard',
    '/admin/settings': 'Settings',
    '/admin/category': 'Categories',
    '/admin/products': 'Products',
    '/admin/product-fields': 'Product fields',
    '/admin/collections': 'Collections',
    '/admin/coupons': 'Coupons',
    '/admin/online-store': 'Online store',
    '/admin/orders': 'Orders',
    '/admin/reviews': 'Reviews',
    '/admin/customers': 'Customers',
    '/admin/attention': 'Needs attention',
};

const OWNER_ONLY = new Set(['admin-settings', 'admin-coupons', 'admin-attention']);

export const meta: Route.MetaFunction = ({ matches, location }) =>
    privatePageMeta(siteFromMatches(matches).storeName, `${TITLES[location.pathname.replace(/\/$/, '')] || 'Admin'} · Admin`);

export default function AdminRoutesLayout() {
    const matches = useMatches();
    const leafId = matches[matches.length - 1]?.id ?? '';
    const page = (
        <AdminLayout>
            <Outlet />
        </AdminLayout>
    );
    return OWNER_ONLY.has(leafId) ? <ProtectedRoute requireOwner>{page}</ProtectedRoute> : <ProtectedRoute requireStoreTeam>{page}</ProtectedRoute>;
}
