import { redirect } from 'react-router';
import type { Route } from './+types/redirect';

/** Old or shorthand addresses, permanently redirected so bookmarks and links keep working. */
const REDIRECTS: Record<string, string> = {
    '/merchant/signup': '/login',
    '/admin': '/admin/dashboard',
    '/admin/storefront': '/admin/settings',
    '/admin/payments': '/admin/settings?tab=payments',
    '/admin/users': '/admin/customers',
};

export function loader({ request }: Route.LoaderArgs) {
    const path = new URL(request.url).pathname.replace(/\/$/, '') || '/';
    throw redirect(REDIRECTS[path] ?? '/', 301);
}

export default function Redirect() {
    return null;
}
