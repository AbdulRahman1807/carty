import type { MetaDescriptor } from 'react-router';
import type { StorefrontConfig, StorefrontOrganization } from '../types/storefront';
import { DEFAULT_STOREFRONT_CONFIG } from '../contexts/StorefrontContext';
import type { SiteInfo } from './seo';

/** What the root route's loader returns (root.tsx): the store's public settings. */
export interface RootLoaderData {
    storefront: { organization: StorefrontOrganization; storefront_config: StorefrontConfig } | null;
    /** A draft store, not open to the public: rendered with defaults and never indexed. */
    draft: boolean;
}

/** Site-wide search info from the root loader's data. */
export function siteInfo(rootData: RootLoaderData | undefined): SiteInfo {
    const config = rootData?.storefront?.storefront_config;
    return {
        siteUrl: config?.site_url || '',
        storeName: config?.store_name || DEFAULT_STOREFRONT_CONFIG.store_name,
        description: config?.description,
        logoUrl: config?.logo?.url ?? null,
        noindex: !rootData || rootData.draft,
    };
}

/** The root loader's data from a route's `meta` matches. */
export function rootDataFrom(matches: ReadonlyArray<{ id: string; data?: unknown } | undefined>): RootLoaderData | undefined {
    return matches.find((match) => match?.id === 'root')?.data as RootLoaderData | undefined;
}

export const siteFromMatches = (matches: ReadonlyArray<{ id: string; data?: unknown } | undefined>): SiteInfo =>
    siteInfo(rootDataFrom(matches));

export type { MetaDescriptor };
