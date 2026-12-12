import { createContext, useContext } from 'react';
import type { StorefrontConfig, StorefrontOrganization } from '../types/storefront';

/** The store's public settings and which store this is (StorefrontProvider). */
export interface StorefrontContextType {
  config: StorefrontConfig;
  organization: StorefrontOrganization | null;
  isLoading: boolean;
  error: string | null;
  /** This deployment's store (STORE_SLUG on the server); null until its config has loaded. */
  storeSlug: string | null;
  refetch: () => Promise<void>;
}

/** The public store config's query: the same for everyone, so it stays when someone signs out. */
export const STOREFRONT_CONFIG_KEY = ['storefront-config'];

export const StorefrontContext = createContext<StorefrontContextType | undefined>(undefined);

export const useStorefront = (): StorefrontContextType => {
  const context = useContext(StorefrontContext);
  if (!context) {
    throw new Error('useStorefront must be used within a StorefrontProvider');
  }
  return context;
};
