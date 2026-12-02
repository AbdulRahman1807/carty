import { Outlet, useMatches } from 'react-router';
import type { Route } from './+types/client-only';
import PageSpinner from '../../components/ui/PageSpinner';
import ProtectedRoute from '../../components/auth/ProtectedRoute';
import { privatePageMeta } from '../../lib/seo';
import { siteFromMatches } from '../../lib/site';

/**
 * Personal pages (cart, checkout, account, sign-in): they depend on the shopper's session and
 * browser storage, so they render in the browser only (the server sends the store's header with
 * a spinner), and are kept out of search engines.
 */
export async function clientLoader() {
    return null;
}
clientLoader.hydrate = true as const;

export function HydrateFallback() {
    return <PageSpinner />;
}

/** Page titles by the first part of the path (a layout's meta can't see the page inside it). */
const TITLES: Record<string, string> = {
    cart: 'Cart',
    checkout: 'Checkout',
    'order-confirmation': 'Order confirmation',
    'track-order': 'Track your order',
    'review-order': 'Review your order',
    profile: 'My account',
    login: 'Sign in',
    register: 'Create an account',
    'forgot-password': 'Forgot password',
    'reset-password': 'Reset password',
    'accept-invite': 'Join the team',
    'verify-email': 'Verify your email',
};

/** Pages that need a signed-in shopper. */
const SIGNED_IN_ONLY = new Set(['profile']);

export const meta: Route.MetaFunction = ({ matches, location }) => {
    const section = location.pathname.split('/')[1] ?? '';
    return privatePageMeta(siteFromMatches(matches).storeName, TITLES[section] || 'Account');
};

export default function ClientOnlyLayout() {
    const matches = useMatches();
    const leafId = matches[matches.length - 1]?.id ?? '';
    return SIGNED_IN_ONLY.has(leafId) ? (
        <ProtectedRoute>
            <Outlet />
        </ProtectedRoute>
    ) : (
        <Outlet />
    );
}
