import { apiClient } from './apiService';
import {
  StorefrontPublicResponse,
  StorefrontAdminResponse,
  PaymentStatus,
  LaunchChecklist,
  BrandingAsset,
  StoreBranding,
} from '../types/storefront';

/** What the settings page saves: the store's name, its storefront settings and business settings. */
export interface StorefrontSettingsUpdate {
  name?: string;
  storefront_config?: Record<string, unknown>;
  business_settings?: Record<string, unknown>;
}

/** The answer to publishing or unpublishing the store. */
export interface StoreStatusChange {
  success: boolean;
  message?: string;
}

export const storefrontApi = {
  /**
   * Retrieves public storefront configuration for the store.
   */
  async getPublicConfig(previewSlug?: string): Promise<StorefrontPublicResponse> {
    const headers = previewSlug
      ? { 'X-Preview-Store-Slug': previewSlug, 'X-Preview-Tenant-Slug': previewSlug }
      : undefined;
    const response = await apiClient.get<{ success: boolean; data: StorefrontPublicResponse }>(
      '/storefront/config',
      { headers }
    );
    return response.data.data;
  },

  /**
   * Retrieves admin storefront configuration and business settings.
   */
  async getAdminConfig(): Promise<StorefrontAdminResponse> {
    const response = await apiClient.get<{ success: boolean; data: StorefrontAdminResponse }>(
      '/admin/storefront/config'
    );
    return response.data.data;
  },

  /**
   * Updates admin storefront configuration and/or business settings.
   */
  async updateAdminConfig(payload: StorefrontSettingsUpdate): Promise<StorefrontAdminResponse> {
    const response = await apiClient.patch<{ success: boolean; data: StorefrontAdminResponse }>(
      '/admin/storefront/config',
      payload
    );
    return response.data.data;
  },

  /**
   * Publishes the store, making the storefront publicly visible.
   */
  async publishStore(): Promise<StoreStatusChange> {
    const response = await apiClient.post<StoreStatusChange>(
      '/admin/storefront/publish',
      {}
    );
    return response.data;
  },

  /**
   * Unpublishes the store back to draft mode.
   */
  async unpublishStore(): Promise<StoreStatusChange> {
    const response = await apiClient.post<StoreStatusChange>(
      '/admin/storefront/unpublish',
      {}
    );
    return response.data;
  },

  /**
   * Uploads the store's logo or favicon (replacing the current one). JPEG, PNG, WebP or GIF.
   */
  async uploadBranding(asset: BrandingAsset, file: File): Promise<{ message: string; branding: StoreBranding }> {
    const form = new FormData();
    form.append('file', file);
    const response = await apiClient.put<{ success: boolean; message: string; data: { branding: StoreBranding } }>(
      `/admin/storefront/${asset}`,
      form
    );
    return { message: response.data.message, branding: response.data.data.branding };
  },

  async removeBranding(asset: BrandingAsset): Promise<{ message: string; branding: StoreBranding }> {
    const response = await apiClient.delete<{ success: boolean; message: string; data: { branding: StoreBranding } }>(
      `/admin/storefront/${asset}`
    );
    return { message: response.data.message, branding: response.data.data.branding };
  },

  /**
   * Read-only payment gateway status (mode, key hint, webhook health). Never returns secrets.
   */
  async getPaymentStatus(): Promise<PaymentStatus> {
    const response = await apiClient.get<{ success: boolean; data: PaymentStatus }>(
      '/admin/payment_status'
    );
    return response.data.data;
  },

  /**
   * What the store still needs before taking real orders (read-only).
   */
  async getLaunchChecklist(): Promise<LaunchChecklist> {
    const response = await apiClient.get<{ success: boolean; data: LaunchChecklist }>('/admin/launch_checklist');
    return response.data.data;
  },
};
