/**
 * Which pages a closed (draft) store still serves to the public. Everything a shopper would see
 * shows the "coming soon" page instead; these stay open so the store team can sign in, accept an
 * invitation or reset a password, and reach the admin to finish setting up and publish.
 */
const OPEN_PREFIXES = ['/login', '/forgot-password', '/reset-password/', '/accept-invite/', '/verify-email/', '/admin'];

export function openWhileClosed(pathname: string): boolean {
    const path = pathname.replace(/\/+$/, '') || '/';
    return OPEN_PREFIXES.some((prefix) => {
        const bare = prefix.replace(/\/$/, '');
        return path === bare || path.startsWith(`${bare}/`);
    });
}
