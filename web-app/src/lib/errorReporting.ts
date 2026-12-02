import { isRouteErrorResponse } from 'react-router';

/**
 * Error reporting to Sentry (or a Sentry-compatible server such as GlitchTip), shared by the
 * shoppers' browsers (entry.client.tsx) and server rendering (errorReporting.server.ts). It is off
 * unless the storefront has SENTRY_DSN set.
 *
 * Errors only: no performance tracing, no session replay. Nothing about the shopper is sent: no
 * user details, cookies, headers, request bodies or query strings, and the one-time tokens in
 * links (password reset, invitations, email verification, review requests) are filtered out of
 * every URL, including the page and API addresses recorded in breadcrumbs.
 */

// Paths whose last segment is a one-time token: storefront pages, then the API routes they call.
const TOKEN_IN_PATH = /\/(review-order|reset-password|accept-invite|verify-email|order_reviews|passwords|team_invitations)\/[^/?#]+/g;

export function scrubUrl(url: string): string {
    return url.replace(TOKEN_IN_PATH, '/$1/[Filtered]');
}

type Scrubbable = {
    request?: { url?: string };
    transaction?: string;
    breadcrumbs?: { data?: Record<string, unknown> }[];
};

export function scrubEvent<T extends Scrubbable>(event: T): T {
    if (event.request?.url) event.request.url = scrubUrl(event.request.url);
    if (event.transaction) event.transaction = scrubUrl(event.transaction);
    for (const crumb of event.breadcrumbs ?? []) {
        if (!crumb.data) continue;
        for (const key of ['url', 'from', 'to']) {
            const value = crumb.data[key];
            if (typeof value === 'string') crumb.data[key] = scrubUrl(value);
        }
    }
    return event;
}

/** Settings for Sentry.init in both places. */
export const SENTRY_OPTIONS = {
    sendDefaultPii: false,
    dataCollection: {
        userInfo: false,
        cookies: false,
        httpHeaders: false,
        httpBodies: [],
        urlQueryParams: false,
    },
    beforeSend: scrubEvent,
};

/**
 * The error worth reporting, or null. Responses a route throws on purpose (404 for a missing
 * product, 503 "coming soon") are not errors; one wrapping an unexpected error reports that error.
 */
export function reportableError(error: unknown): unknown {
    if (isRouteErrorResponse(error)) {
        const wrapped = (error as { error?: unknown }).error;
        return wrapped ?? null;
    }
    return error;
}
