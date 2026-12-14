import { useEffect, useState } from 'react';
import {
    isRouteErrorResponse,
    Links,
    Meta,
    Outlet,
    Scripts,
    ScrollRestoration,
    useLoaderData,
    useRouteError,
    useRouteLoaderData,
} from 'react-router';
import { QueryClientProvider } from '@tanstack/react-query';
import { createQueryClient } from './lib/queryClient';
import type { Route } from './+types/root';
import stylesheet from './index.css?url';
import toastStylesheet from 'react-toastify/dist/ReactToastify.css?url';
import { loadRootData } from './lib/rootData.server';
import { SENTRY_DSN } from './lib/errorReporting.server';
import { pageMeta, privatePageMeta } from './lib/seo';
import { isComingSoon, siteInfo, type RootLoaderData } from './lib/site';
import { fontStylesheetUrl, themeVariables } from './lib/theme';
import { DEFAULT_STOREFRONT_CONFIG } from './contexts/storefrontDefaults';
import { StorefrontProvider } from './contexts/StorefrontContext';
import { AuthProvider } from './contexts/AuthContext';
import { CartProvider } from './contexts/CartContext';
import { ChatProvider } from './contexts/ChatContext';
import ToastProvider from './components/ToastProvider';
import AppErrorBoundary from './components/common/ErrorBoundary';
import ComingSoon from './components/ComingSoon';

/**
 * The store's settings for every page; a closed store's shopper pages throw "coming soon". Also
 * the storefront's error-reporting DSN, if any, for shoppers' browsers (entry.client.tsx).
 */
export async function loader({ request, url }: Route.LoaderArgs): Promise<RootLoaderData & { sentryDsn: string | null }> {
    return { ...await loadRootData(request, url), sentryDsn: SENTRY_DSN };
}

// A thrown response's headers (Retry-After on "coming soon") reach the page response only through here.
export const headers: Route.HeadersFunction = ({ errorHeaders, loaderHeaders }) => errorHeaders ?? loaderHeaders;

// Stylesheets are linked (not injected by JavaScript) so the server-rendered page is styled at once.
// That is also why the app imports react-toastify from 'react-toastify/unstyled': the default entry
// inserts a <style> tag at the top of <head> on load, which breaks hydration of the document.
export const links: Route.LinksFunction = () => [
    { rel: 'preconnect', href: 'https://fonts.googleapis.com' },
    { rel: 'preconnect', href: 'https://fonts.gstatic.com', crossOrigin: 'anonymous' },
    { rel: 'stylesheet', href: stylesheet },
    { rel: 'stylesheet', href: toastStylesheet },
];

export const meta: Route.MetaFunction = ({ loaderData: rootData, error, location }) => {
    if (isComingSoon(error)) {
        return privatePageMeta(error.data.comingSoon?.storefront_config.store_name || DEFAULT_STOREFRONT_CONFIG.store_name, 'Coming soon');
    }
    return pageMeta(siteInfo(rootData), { path: location.pathname });
};

export function Layout({ children }: { children: React.ReactNode }) {
    const rootData = useRouteLoaderData<typeof loader>('root');
    // When the root loader threw (a closed store's "coming soon"), its branding comes with the error.
    const error = useRouteError();
    const config = rootData?.storefront?.storefront_config
        ?? (isComingSoon(error) ? error.data.comingSoon?.storefront_config : undefined)
        ?? DEFAULT_STOREFRONT_CONFIG;
    return (
        <html lang="en-IN" data-theme={config.theme || 'modern'} style={themeVariables(config) as React.CSSProperties}>
            <head>
                <meta charSet="utf-8" />
                <meta name="viewport" content="width=device-width, initial-scale=1" />
                {/* MUI's style engine (used by the admin data grids) looks for this tag when it loads
                    and, if the page doesn't have one, adds it to the top of <head> straight away,
                    before React hydrates. React then finds a <head> that doesn't match the server's,
                    throws the server-rendered document away and renders it again, and MUI goes on
                    writing its styles into the discarded <head>, leaving the grids unstyled. Rendering
                    the tag here means nothing is added.
                    https://mui.com/material-ui/integrations/interoperability/#css-injection-order */}
                <meta name="emotion-insertion-point" content="" />
                <Meta />
                <Links />
                <link rel="stylesheet" href={fontStylesheetUrl(config.typography)} />
                {rootData?.sentryDsn && <meta name="sentry-dsn" content={rootData.sentryDsn} />}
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
    const [queryClient] = useState(createQueryClient);

    // The page is live (hydrated): its buttons work. Browser tests wait for this before clicking,
    // since a click on the server-rendered HTML before then does nothing.
    useEffect(() => {
        document.documentElement.dataset.hydrated = 'true';
    }, []);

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
    if (isComingSoon(error)) return <ComingSoon config={error.data.comingSoon?.storefront_config ?? DEFAULT_STOREFRONT_CONFIG} />;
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
