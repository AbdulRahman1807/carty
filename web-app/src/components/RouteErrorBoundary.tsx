import { isRouteErrorResponse, useRouteError } from 'react-router';
import NotFound from '../pages/NotFound';

/**
 * Errors from a storefront page's loader: a missing product, collection or category shows the
 * 404 page (with a real 404 status, set by the loader); anything else a short apology.
 */
export default function RouteErrorBoundary() {
    const error = useRouteError();
    if (isRouteErrorResponse(error) && error.status === 404) return <NotFound />;
    if (import.meta.env.DEV) console.error(error);
    return (
        <div className="max-w-md mx-auto px-4 py-24 text-center">
            <h1 className="text-2xl font-bold text-neutral-900">Something went wrong</h1>
            <p className="text-neutral-600 mt-2">Please refresh the page or try again in a moment.</p>
        </div>
    );
}
