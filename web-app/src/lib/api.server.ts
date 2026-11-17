import { data } from 'react-router';

/**
 * The Rails API as seen from the storefront's server-side rendering (route loaders). Only
 * imported by route loaders: the `.server` suffix keeps it out of the browser bundle.
 *
 * Read-only requests forward the shopper's cookies, so a signed-in owner previewing a draft
 * store sees the same page they would in the browser.
 */

/** Where Rails listens from the SSR server (the `backend` service in docker compose). */
const API_ORIGIN = (process.env.API_ORIGIN || 'http://127.0.0.1:3000').replace(/\/$/, '');

export class ApiError extends Error {
    /** The response's `data`, when an error response carries some (a draft store's branding). */
    constructor(public status: number, message: string, public data?: unknown) {
        super(message);
    }
}

type Envelope<T> = { success?: boolean; data: T; error?: string };

/** GET /api/v1{path} and return the response's `data`. Throws ApiError for non-2xx responses. */
export async function apiGet<T>(request: Request, path: string, params?: Record<string, string | number | undefined>): Promise<T> {
    const url = new URL(`${API_ORIGIN}/api/v1${path}`);
    Object.entries(params ?? {}).forEach(([key, value]) => {
        if (value !== undefined && value !== '') url.searchParams.set(key, String(value));
    });
    // A team member previewing a draft store opens it with ?preview_store_slug=…
    const preview = new URL(request.url).searchParams.get('preview_store_slug');
    if (preview) url.searchParams.set('preview_store_slug', preview);

    const headers: Record<string, string> = { Accept: 'application/json' };
    const cookie = request.headers.get('Cookie');
    if (cookie) headers.Cookie = cookie;
    const forwardedFor = request.headers.get('X-Forwarded-For');
    if (forwardedFor) headers['X-Forwarded-For'] = forwardedFor;

    const response = await fetch(url, { headers });
    if (!response.ok) {
        const body = await response.json().catch(() => null) as Envelope<unknown> | null;
        throw new ApiError(response.status, body?.error || response.statusText, body?.data);
    }
    const body = await response.json() as Envelope<T>;
    return body.data;
}

/**
 * Like apiGet, for a page's main record: when the API says it doesn't exist (404) or isn't
 * public (403, e.g. a draft store), the page answers with a real 404.
 */
export async function apiGetOrNotFound<T>(request: Request, path: string, params?: Record<string, string | number | undefined>): Promise<T> {
    try {
        return await apiGet<T>(request, path, params);
    } catch (error) {
        if (error instanceof ApiError && (error.status === 404 || error.status === 403)) {
            throw data('Not found', { status: 404 });
        }
        throw error;
    }
}

/** For a page's secondary data: what the API returns, or the fallback if the store is closed. */
export async function apiGetOr<T>(request: Request, path: string, fallback: T, params?: Record<string, string | number | undefined>): Promise<T> {
    try {
        return await apiGet<T>(request, path, params);
    } catch (error) {
        if (error instanceof ApiError && (error.status === 403 || error.status === 404)) return fallback;
        throw error;
    }
}
