import { apiClient } from './apiService';
import {
  StorefrontPublicResponse,
  StorefrontAdminResponse,
  PaymentStatus,
  LaunchChecklist
} from '../types/storefront';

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
  async updateAdminConfig(payload: any): Promise<StorefrontAdminResponse> {
    const response = await apiClient.patch<{ success: boolean; data: StorefrontAdminResponse }>(
      '/admin/storefront/config',
      payload
    );
    return response.data.data;
  },

  /**
   * Publishes the store, making the storefront publicly visible.
   */
  async publishStore(): Promise<any> {
    const response = await apiClient.post<{ success: boolean; message: string; data: any }>(
      '/admin/storefront/publish',
      {}
    );
    return response.data;
  },

  /**
   * Unpublishes the store back to draft mode.
   */
  async unpublishStore(): Promise<any> {
    const response = await apiClient.post<{ success: boolean; message: string; data: any }>(
      '/admin/storefront/unpublish',
      {}
    );
    return response.data;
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
