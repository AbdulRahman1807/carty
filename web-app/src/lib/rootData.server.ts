import { data } from 'react-router';
import { apiGet, ApiError } from './api.server';
import { closedStorefront, type ComingSoonData, type RootLoaderData, type RootStorefront } from './site';
import { openWhileClosed } from './storeAccess';

/** How long a visitor (or crawler) is asked to wait before trying a closed store again. */
const RETRY_AFTER_SECONDS = '3600';

/**
 * The store's public settings, loaded on the server for every page (the root route's loader): the
 * header, footer, theme and search metadata all come from them.
 *
 * A draft store refuses them to the public (403), sharing only its branding. Shopper pages then
 * answer "coming soon" with 503 Service Unavailable, the status for a site that is temporarily
 * closed; sign-in and the admin stay open so the team can finish and publish. The store team,
 * signed in, gets the full settings and sees the store as it will look.
 */
export async function loadRootData(request: Request): Promise<RootLoaderData> {
    let storefront: RootStorefront;
    try {
        storefront = await apiGet<RootStorefront>(request, '/storefront/config');
    } catch (error) {
        if (!(error instanceof ApiError && error.status === 403)) {
            throw data('The store is temporarily unavailable. Please try again in a moment.', { status: 503 });
        }
        const branding = closedStorefront(error.data);
        if (!openWhileClosed(new URL(request.url).pathname)) {
            throw data<ComingSoonData>({ comingSoon: branding }, { status: 503, headers: { 'Retry-After': RETRY_AFTER_SECONDS } });
        }
        return { storefront: branding, draft: true, closed: true };
    }
    return { storefront, draft: storefront.organization.status === 'draft', closed: false };
}
