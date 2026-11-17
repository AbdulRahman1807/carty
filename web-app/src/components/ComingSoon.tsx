import { Link } from 'react-router';
import type { StorefrontConfig } from '../types/storefront';
import { ROUTES } from '../config/routes.constants';
import { themeVariables } from '../lib/theme';
import ResponsiveImage from './ui/ResponsiveImage';

interface ComingSoonProps {
    /** The store's name, logo and theme (all a draft store shares with the public). */
    config: Pick<StorefrontConfig, 'store_name' | 'tagline' | 'logo' | 'logo_url' | 'colors' | 'typography'>;
}

/**
 * What the public sees while the store is a draft: the store's name and logo in its own colours,
 * and a way in for the store team. Rendered with a 503 status and kept out of search engines.
 */
export default function ComingSoon({ config }: ComingSoonProps) {
    const logo = config.logo ?? (config.logo_url || null);

    return (
        <main
            className="min-h-screen flex flex-col items-center justify-center px-4 py-16 bg-neutral-50 text-center"
            style={themeVariables(config) as React.CSSProperties}
        >
            {logo && (
                <ResponsiveImage image={logo} alt={config.store_name} sizes="160px" priority className="h-16 w-auto max-w-[200px] object-contain mb-8" />
            )}
            <p className="text-sm font-semibold uppercase tracking-widest text-primary-700">Coming soon</p>
            <h1 className="mt-3 text-3xl sm:text-4xl font-bold tracking-tight text-neutral-900">{config.store_name}</h1>
            {config.tagline && <p className="mt-3 max-w-md text-lg text-neutral-600">{config.tagline}</p>}
            <p className="mt-6 max-w-md text-neutral-600">We’re getting the store ready. Please check back soon.</p>
            <Link to={ROUTES.LOGIN} className="mt-12 text-sm text-neutral-500 underline-offset-4 hover:text-neutral-700 hover:underline">
                Store team? Sign in
            </Link>
        </main>
    );
}
