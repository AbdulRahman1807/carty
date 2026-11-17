import { useState } from 'react';
import {
    isRouteErrorResponse,
    Links,
    Meta,
    Outlet,
    Scripts,
    ScrollRestoration,
    data,
    useLoaderData,
    useRouteLoaderData,
} from 'react-router';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import type { Route } from './+types/root';
import stylesheet from './index.css?url';
import toastStylesheet from 'react-toastify/dist/ReactToastify.css?url';
import { apiGet, ApiError } from './lib/api.server';
import { pageMeta } from './lib/seo';
import { siteInfo, type RootLoaderData } from './lib/site';
import { themeVariables } from './lib/theme';
import { DEFAULT_STOREFRONT_CONFIG, StorefrontProvider } from './contexts/StorefrontContext';
import { AuthProvider } from './contexts/AuthContext';
import { CartProvider } from './contexts/CartContext';
import { ChatProvider } from './contexts/ChatContext';
import ToastProvider from './components/ToastProvider';
import AppErrorBoundary from './components/common/ErrorBoundary';

/**
 * The store's public settings, loaded on the server for every page: the header, footer, theme and
 * search metadata all come from it. A draft store refuses them to the public (403); the page then
 * renders with the defaults and is kept out of search engines.
 */
export async function loader({ request }: Route.LoaderArgs): Promise<RootLoaderData> {
    try {
        const storefront = await apiGet<NonNullable<RootLoaderData['storefront']>>(request, '/storefront/config');
        return { storefront, draft: false };
    } catch (error) {
        if (error instanceof ApiError && error.status === 403) return { storefront: null, draft: true };
        throw data('The store is temporarily unavailable. Please try again in a moment.', { status: 503 });
    }
}

// Stylesheets are linked (not injected by JavaScript) so the server-rendered page is styled at once.
// That is also why the app imports react-toastify from 'react-toastify/unstyled': the default entry
// inserts a <style> tag at the top of <head> on load, which breaks hydration of the document.
export const links: Route.LinksFunction = () => [
    { rel: 'preconnect', href: 'https://fonts.googleapis.com' },
    { rel: 'preconnect', href: 'https://fonts.gstatic.com', crossOrigin: 'anonymous' },
    { rel: 'stylesheet', href: stylesheet },
    { rel: 'stylesheet', href: toastStylesheet },
];

export const meta: Route.MetaFunction = ({ data: rootData, location }) =>
    pageMeta(siteInfo(rootData), { path: location.pathname });

export function Layout({ children }: { children: React.ReactNode }) {
    const rootData = useRouteLoaderData<typeof loader>('root');
    const config = rootData?.storefront?.storefront_config ?? DEFAULT_STOREFRONT_CONFIG;
    return (
        <html lang="en-IN" data-theme={config.theme || 'modern'} style={themeVariables(config) as React.CSSProperties}>
            <head>
                <meta charSet="utf-8" />
                <meta name="viewport" content="width=device-width, initial-scale=1" />
                <Meta />
                <Links />
                <link rel="icon" href={config.favicon_url || '/logo.svg'} />
                {config.apple_touch_icon_url && <link rel="apple-touch-icon" href={config.apple_touch_icon_url} />}
            </head>
            <body>
                {children}
                <div id="modal-root" />
                <ScrollRestoration />
                <Scripts />
            </body>
        </html>
    );
}

export default function App() {
    const { storefront } = useLoaderData<typeof loader>();
    // One client per browser session (and per server request): never shared between shoppers.
    const [queryClient] = useState(() => new QueryClient({
        defaultOptions: { queries: { retry: 1, refetchOnWindowFocus: false } },
    }));

    return (
        <AppErrorBoundary>
            <QueryClientProvider client={queryClient}>
                <StorefrontProvider initialConfig={storefront?.storefront_config} initialOrganization={storefront?.organization}>
                    <AuthProvider>
                        <CartProvider>
                            <ChatProvider>
                                <ToastProvider />
                                <Outlet />
                            </ChatProvider>
                        </CartProvider>
                    </AuthProvider>
                </StorefrontProvider>
            </QueryClientProvider>
        </AppErrorBoundary>
    );
}

/** Errors no route handled: the store being unreachable, or a bug. */
export function ErrorBoundary({ error }: Route.ErrorBoundaryProps) {
    const unavailable = isRouteErrorResponse(error) && error.status === 503;
    if (!unavailable && import.meta.env.DEV) console.error(error);
    return (
        <main className="min-h-screen flex items-center justify-center px-4 bg-neutral-50">
            <div className="max-w-md text-center">
                <h1 className="text-2xl font-bold text-neutral-900">{unavailable ? 'We’ll be right back' : 'Something went wrong'}</h1>
                <p className="text-neutral-600 mt-2">
                    {unavailable ? 'The store is temporarily unavailable. Please try again in a moment.' : 'Please refresh the page or try again later.'}
                </p>
                <a href="/" className="inline-block mt-6 font-semibold text-primary-700 hover:text-primary-800">Go to the homepage</a>
            </div>
        </main>
    );
}
