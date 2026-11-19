import { createContext, useContext } from 'react';
import type { StorefrontConfig, StorefrontOrganization } from '../types/storefront';

/** The store's public settings and which store this is (StorefrontProvider). */
export interface StorefrontContextType {
  config: StorefrontConfig;
  organization: StorefrontOrganization | null;
  isLoading: boolean;
  error: string | null;
  tenantSlug: string | null;
  setTenant: (slug: string) => void;
  refetch: () => Promise<void>;
}

export const StorefrontContext = createContext<StorefrontContextType | undefined>(undefined);

export const useStorefront = (): StorefrontContextType => {
  const context = useContext(StorefrontContext);
  if (!context) {
    throw new Error('useStorefront must be used within a StorefrontProvider');
  }
  return context;
};
