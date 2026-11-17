// web-app/src/contexts/StorefrontContext.tsx
import React, { createContext, useContext, useEffect, useState, useCallback } from 'react';
import { StorefrontConfig, StorefrontOrganization } from '../types/storefront';
import { storefrontApi } from '../api/storefront';
import { getStoreSlugFromLocation, setStoreSlug as setStoredStoreSlug } from '../utils/storeResolution';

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
    show_featured_products: true,
    show_new_arrivals: true,
    show_categories: true,
    show_promotions: true,
    show_newsletter: true,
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
// type attribute is dropped so the browser goes by the file itself (index.html declares SVG).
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

/**
 * Converts #RRGGBB or #RGB to 'R G B' space for CSS custom property blending
 */
export function hexToRgbValues(hex: string): string | null {
  if (!hex || typeof hex !== 'string') return null;
  let cleanHex = hex.trim().replace(/^#/, '');
  if (cleanHex.length === 3) {
    cleanHex = cleanHex.split('').map(c => c + c).join('');
  }
  if (!/^[0-9a-fA-F]{6}$/.test(cleanHex)) return null;

  const r = parseInt(cleanHex.substring(0, 2), 16);
  const g = parseInt(cleanHex.substring(2, 4), 16);
  const b = parseInt(cleanHex.substring(4, 6), 16);
  return `${r} ${g} ${b}`;
}

export const StorefrontProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [tenantSlug, setTenantSlugState] = useState<string | null>(() => getStoreSlugFromLocation());
  const [config, setConfig] = useState<StorefrontConfig>(DEFAULT_STOREFRONT_CONFIG);
  const [organization, setOrganization] = useState<StorefrontOrganization | null>(() => 
    tenantSlug ? { id: 1, name: 'Store', slug: tenantSlug } : null
  );
  const [isLoading, setIsLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  const applyBrandingToDOM = useCallback((activeConfig: StorefrontConfig) => {
    if (typeof document === 'undefined') return;

    const root = document.documentElement;

    // 1. Theme Attribute
    root.setAttribute('data-theme', activeConfig.theme || 'modern');

    // 2. Direct Brand CSS variables
    if (activeConfig.colors?.primary) {
      root.style.setProperty('--brand-primary', activeConfig.colors.primary);
      const rgb = hexToRgbValues(activeConfig.colors.primary);
      if (rgb) root.style.setProperty('--color-primary-500', rgb);
    }
    if (activeConfig.colors?.accent) {
      root.style.setProperty('--brand-accent', activeConfig.colors.accent);
      const rgb = hexToRgbValues(activeConfig.colors.accent);
      if (rgb) root.style.setProperty('--color-accent-500', rgb);
    }
    if (activeConfig.colors?.secondary) {
      root.style.setProperty('--brand-secondary', activeConfig.colors.secondary);
      const rgb = hexToRgbValues(activeConfig.colors.secondary);
      if (rgb) root.style.setProperty('--color-secondary-500', rgb);
    }
    if (activeConfig.colors?.neutral) {
      root.style.setProperty('--brand-neutral', activeConfig.colors.neutral);
    }

    // 3. Typography
    if (activeConfig.typography?.font_family) {
      root.style.setProperty('--brand-font', `'${activeConfig.typography.font_family}', sans-serif`);
    }
    if (activeConfig.typography?.heading_font) {
      root.style.setProperty('--brand-heading-font', `'${activeConfig.typography.heading_font}', sans-serif`);
    }

    // 4. Document Title & Favicon
    if (activeConfig.store_name) {
      document.title = activeConfig.tagline
        ? `${activeConfig.store_name} | ${activeConfig.tagline}`
        : activeConfig.store_name;
    }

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
    } catch (err: any) {
      console.warn(`[StorefrontProvider] Could not load storefront config.`, err);
      applyBrandingToDOM(DEFAULT_STOREFRONT_CONFIG);
    } finally {
      setIsLoading(false);
    }
  }, [applyBrandingToDOM]);

  useEffect(() => {
    fetchConfig(tenantSlug);
  }, [tenantSlug, fetchConfig]);

  const setTenant = useCallback((newSlug: string) => {
    if (!newSlug || newSlug === tenantSlug) return;
    setStoredStoreSlug(newSlug);
    setTenantSlugState(newSlug);
  }, [tenantSlug]);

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
