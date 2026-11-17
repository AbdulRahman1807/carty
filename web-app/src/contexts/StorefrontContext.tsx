// web-app/src/contexts/StorefrontContext.tsx
import React, { createContext, useContext, useEffect, useState, useCallback } from 'react';
import { StorefrontConfig, StorefrontOrganization } from '../types/storefront';
import { storefrontApi } from '../api/storefront';
import { getStoreSlugFromLocation, setStoreSlug as setStoredStoreSlug } from '../utils/storeResolution';
import { themeVariables } from '../lib/theme';

export const DEFAULT_STOREFRONT_CONFIG: StorefrontConfig = {
  store_name: 'Carty',
  tagline: 'Modern Fashion and Lifestyle',
  description: 'Your trusted e-commerce destination for quality products at great prices.',
  logo_url: '/logo.svg',
  favicon_url: '/favicon.ico',
  theme: 'modern',
  colors: {
    primary: '#7c3aed',
    accent: '#ec4899',
    secondary: '#14b8a6',
    neutral: '#171717',
  },
  typography: {
    font_family: 'Inter',
    heading_font: 'Outfit',
  },
  layout: {
    banner_style: 'standard',
    product_grid_columns: 4,
  },
  contact: {
    email: '',
    phone: '',
    address: '',
  },
  social_links: {
    facebook: 'https://facebook.com',
    twitter: 'https://twitter.com',
    instagram: 'https://instagram.com',
    linkedin: 'https://linkedin.com',
  },
  navigation: [
    { label: 'Home', path: '/' },
    { label: 'Products', path: '/products' },
  ],
  footer: {
    about_text: 'Your trusted e-commerce destination for quality products at great prices.',
    copyright_text: '© 2026 Carty. All rights reserved.',
    quick_links: [
      { label: 'Home', path: '/' },
      { label: 'Products', path: '/products' },
      { label: 'Shopping Cart', path: '/cart' },
    ],
    customer_service_links: [
      { label: 'Contact Us', path: '/contact' },
      { label: 'Shipping Info', path: '/shipping' },
      { label: 'Returns', path: '/returns' },
    ],
  },
  policies: {
    free_shipping_threshold: 999.0,
    return_window_days: 14,
  },
};

export interface StorefrontContextType {
  config: StorefrontConfig;
  organization: StorefrontOrganization | null;
  isLoading: boolean;
  error: string | null;
  tenantSlug: string | null;
  setTenant: (slug: string) => void;
  refetch: () => Promise<void>;
}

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

export const StorefrontContext = createContext<StorefrontContextType | undefined>(undefined);


interface StorefrontProviderProps {
  children: React.ReactNode;
  /** The config the server rendered the page with (root loader), so there is no second fetch. */
  initialConfig?: StorefrontConfig | null;
  initialOrganization?: StorefrontOrganization | null;
}

export const StorefrontProvider: React.FC<StorefrontProviderProps> = ({ children, initialConfig, initialOrganization }) => {
  const [tenantSlug, setTenantSlugState] = useState<string | null>(() => getStoreSlugFromLocation());
  const [config, setConfig] = useState<StorefrontConfig>(initialConfig ?? DEFAULT_STOREFRONT_CONFIG);
  const [organization, setOrganization] = useState<StorefrontOrganization | null>(() =>
    initialOrganization ?? (tenantSlug ? { id: 1, name: 'Store', slug: tenantSlug } : null)
  );
  const [isLoading, setIsLoading] = useState<boolean>(!initialConfig);
  const [error, setError] = useState<string | null>(null);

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

  const fetchConfig = useCallback(async (slug?: string | null) => {
    setIsLoading(true);
    setError(null);
    try {
      const data = await storefrontApi.getPublicConfig(slug || undefined);
      if (data && data.storefront_config) {
        setConfig(data.storefront_config);
        setOrganization(data.organization);
        applyBrandingToDOM(data.storefront_config);
      }
    } catch (err: unknown) {
      console.warn(`[StorefrontProvider] Could not load storefront config.`, err);
      applyBrandingToDOM(DEFAULT_STOREFRONT_CONFIG);
    } finally {
      setIsLoading(false);
    }
  }, [applyBrandingToDOM]);

  // Only fetched in the browser when the server didn't provide the config.
  const hasInitialConfig = Boolean(initialConfig);
  useEffect(() => {
    if (!hasInitialConfig) fetchConfig(tenantSlug);
  }, [tenantSlug, fetchConfig, hasInitialConfig]);

  const setTenant = useCallback((newSlug: string) => {
    if (!newSlug || newSlug === tenantSlug) return;
    setStoredStoreSlug(newSlug);
    setTenantSlugState(newSlug);
    fetchConfig(newSlug);
  }, [tenantSlug, fetchConfig]);

  const refetch = useCallback(async () => {
    await fetchConfig(tenantSlug);
  }, [fetchConfig, tenantSlug]);

  return (
    <StorefrontContext.Provider
      value={{
        config,
        organization,
        isLoading,
        error,
        tenantSlug,
        setTenant,
        refetch,
      }}
    >
      {children}
    </StorefrontContext.Provider>
  );
};

export const useStorefront = (): StorefrontContextType => {
  const context = useContext(StorefrontContext);
  if (!context) {
    throw new Error('useStorefront must be used within a StorefrontProvider');
  }
  return context;
};
