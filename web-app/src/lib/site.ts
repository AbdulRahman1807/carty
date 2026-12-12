import { isRouteErrorResponse, type MetaDescriptor } from 'react-router';
import type { StorefrontConfig, StorefrontOrganization } from '../types/storefront';
import { DEFAULT_STOREFRONT_CONFIG } from '../contexts/storefrontDefaults';
import type { SiteInfo } from './seo';

export type RootStorefront = { organization: StorefrontOrganization; storefront_config: StorefrontConfig };

/** What the root route's loader returns (root.tsx): the store's public settings. */
export interface RootLoaderData {
    storefront: RootStorefront | null;
    /** The store isn't published yet (or was unpublished): never indexed. */
    draft: boolean;
    /**
     * A draft store seen by someone outside the store team: only its branding is known, and
     * shopper pages show "coming soon" (lib/storeAccess.ts lists the pages that stay open).
     */
    closed: boolean;
}

/** Thrown by the root loader for a shopper page of a closed store; root.tsx shows "coming soon". */
export interface ComingSoonData {
    comingSoon: RootStorefront | null;
}

export const isComingSoon = (error: unknown): error is { status: number; data: ComingSoonData } =>
    isRouteErrorResponse(error) && error.status === 503 && !!(error.data as ComingSoonData | null)?.comingSoon;

/** A closed store's branding (what the API shares with the 403) over the default settings. */
export function closedStorefront(data: unknown): RootStorefront | null {
    const given = data as Partial<RootStorefront> | undefined;
    if (!given?.organization || !given.storefront_config) return null;
    return {
        organization: given.organization,
        storefront_config: { ...DEFAULT_STOREFRONT_CONFIG, ...given.storefront_config },
    };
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
export function rootDataFrom(matches: ReadonlyArray<{ id: string; loaderData?: unknown } | undefined>): RootLoaderData | undefined {
    return matches.find((match) => match?.id === 'root')?.loaderData as RootLoaderData | undefined;
}

export const siteFromMatches = (matches: ReadonlyArray<{ id: string; loaderData?: unknown } | undefined>): SiteInfo =>
    siteInfo(rootDataFrom(matches));

export type { MetaDescriptor };
