// web-app/src/contexts/StorefrontContext.tsx
import React, { useCallback } from 'react';
import { useQuery } from '@tanstack/react-query';
import { STOREFRONT_CONFIG_KEY, StorefrontContext } from './useStorefront';
import { DEFAULT_STOREFRONT_CONFIG } from './storefrontDefaults';
import { StorefrontConfig, StorefrontOrganization } from '../types/storefront';
import { storefrontApi } from '../api/storefront';
import { themeVariables } from '../lib/theme';

// Points a <link> in <head> (favicon, home-screen icon) at a URL, creating it if needed. The
// type attribute is dropped so the browser goes by the file itself (it may be SVG, PNG or ICO).
function setHeadLink(selector: string, rel: string, href: string) {
  let link = document.querySelector<HTMLLinkElement>(selector);
  if (!link) {
    link = document.createElement('link');
    link.rel = rel;
    document.head.appendChild(link);
  }
  link.removeAttribute('type');
  link.href = href;
}

interface StorefrontProviderProps {
  children: React.ReactNode;
  /** The config the server rendered the page with (root loader), so there is no second fetch. */
  initialConfig?: StorefrontConfig | null;
  initialOrganization?: StorefrontOrganization | null;
}

export const StorefrontProvider: React.FC<StorefrontProviderProps> = ({ children, initialConfig, initialOrganization }) => {
  // The server renders the theme onto <html> (root.tsx); this keeps it current after a refetch
  // (for example when the owner uploads a new favicon).
  const applyBrandingToDOM = useCallback((activeConfig: StorefrontConfig) => {
    if (typeof document === 'undefined') return;

    const root = document.documentElement;
    root.setAttribute('data-theme', activeConfig.theme || 'modern');
    Object.entries(themeVariables(activeConfig)).forEach(([name, value]) => root.style.setProperty(name, value));

    if (activeConfig.favicon_url) {
      setHeadLink("link[rel~='icon']", 'icon', activeConfig.favicon_url);
    }
    if (activeConfig.apple_touch_icon_url) {
      setHeadLink("link[rel='apple-touch-icon']", 'apple-touch-icon', activeConfig.apple_touch_icon_url);
    }
  }, []);

  // Fetched in the browser only when the server didn't provide the config, and again on refetch.
  const { data, isFetching: isLoading, refetch: refetchQuery } = useQuery({
    queryKey: STOREFRONT_CONFIG_KEY,
    queryFn: async () => {
      try {
        const data = await storefrontApi.getPublicConfig();
        if (!data?.storefront_config) throw new Error('The store sent no storefront config');
        applyBrandingToDOM(data.storefront_config);
        return { storefront_config: data.storefront_config, organization: data.organization ?? null };
      } catch (err: unknown) {
        console.warn(`[StorefrontProvider] Could not load storefront config.`, err);
        applyBrandingToDOM(DEFAULT_STOREFRONT_CONFIG);
        throw err;
      }
    },
    initialData: initialConfig ? { storefront_config: initialConfig, organization: initialOrganization ?? null } : undefined,
    staleTime: Infinity,
  });
  const config: StorefrontConfig = data?.storefront_config ?? DEFAULT_STOREFRONT_CONFIG;
  const organization: StorefrontOrganization | null = data?.organization ?? null;

  const refetch = useCallback(async () => {
    await refetchQuery();
  }, [refetchQuery]);

  return (
    <StorefrontContext.Provider
      value={{
        config,
        organization,
        isLoading,
        error: null,
        storeSlug: organization?.slug ?? null,
        refetch,
      }}
    >
      {children}
    </StorefrontContext.Provider>
  );
};
