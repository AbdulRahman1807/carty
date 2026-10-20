// web-app/src/utils/storeResolution.ts

const RESERVED_SUBDOMAINS = [
  'www', 'api', 'app', 'admin', 'mail', 'localhost', 'test',
  'static', 'assets', 'ingress', 'system'
];
const STORAGE_KEY = 'carty_store_slug';

export function isDevEnvironment(): boolean {
  if (typeof window === 'undefined') return false;
  try {
    if (import.meta && import.meta.env && import.meta.env.DEV) {
      return true;
    }
  } catch {
    // ignore
  }
  const host = window.location.hostname;
  return host === 'localhost' || host === '127.0.0.1' || host === '0.0.0.0' || host.endsWith('.local');
}

/**
 * Extracts preview store slug from location URL parameters for draft preview mode.
 */
export function getPreviewStoreSlugFromLocation(): string | null {
  if (typeof window === 'undefined') return null;
  const urlParams = new URLSearchParams(window.location.search);
  const previewSlug = urlParams.get('preview_store_slug') ||
                      urlParams.get('preview_store') ||
                      urlParams.get('preview_tenant_slug') ||
                      urlParams.get('preview_tenant');
  if (previewSlug && previewSlug.trim()) {
    return previewSlug.trim().toLowerCase();
  }
  return null;
}

/**
 * Resolves the store identifier from the host, storage, or URL.
 * In a client deployment, the application loads its configured store identity directly.
 * In development, URL query parameter (?store=xxx) or sessionStorage can be used for testing.
 */
export function getStoreSlugFromLocation(): string | null {
  if (typeof window === 'undefined') return null;

  // 0. Authenticated preview parameter check (Supported across all environments)
  const previewSlug = getPreviewStoreSlugFromLocation();
  if (previewSlug) {
    return previewSlug;
  }

  // 1. Production / Staging Subdomain check (e.g. acme.cartyshop.store or acme.domain.com)
  const host = window.location.hostname;
  const parts = host.split('.');
  if (parts.length > 2) {
    const subdomain = parts[0].toLowerCase();
    if (!RESERVED_SUBDOMAINS.includes(subdomain) && !/^\d+$/.test(subdomain)) {
      return subdomain;
    }
  }

  // 2. Development overrides ONLY
  if (isDevEnvironment()) {
    const urlParams = new URLSearchParams(window.location.search);
    const paramSlug = urlParams.get('store') ||
                      urlParams.get('store_slug') ||
                      urlParams.get('tenant') ||
                      urlParams.get('tenant_slug');
    if (paramSlug && paramSlug.trim()) {
      const cleaned = paramSlug.trim().toLowerCase();
      try {
        sessionStorage.setItem(STORAGE_KEY, cleaned);
      } catch {
        // storage unavailable
      }
      return cleaned;
    }

    // In dev, check session storage
    try {
      const stored = sessionStorage.getItem(STORAGE_KEY) || sessionStorage.getItem('carty_tenant_slug');
      if (stored && stored.trim()) {
        return stored.trim().toLowerCase();
      }
    } catch {
      // storage unavailable
    }

    // Default for pure local development convenience
    return 'carty';
  }

  // In production, missing or unmapped host fails closed: returns null
  return null;
}

export function setStoreSlug(slug: string): void {
  if (typeof window === 'undefined') return;
  try {
    sessionStorage.setItem(STORAGE_KEY, slug.trim().toLowerCase());
  } catch {
    // ignore
  }
}

export function clearStoreSlug(): void {
  if (typeof window === 'undefined') return;
  try {
    sessionStorage.removeItem(STORAGE_KEY);
  } catch {
    // ignore
  }
}

// Backward-compatibility aliases
export const getPreviewTenantSlugFromLocation = getPreviewStoreSlugFromLocation;
export const getTenantSlugFromLocation = getStoreSlugFromLocation;
export const setTenantSlug = setStoreSlug;
export const clearTenantSlug = clearStoreSlug;
