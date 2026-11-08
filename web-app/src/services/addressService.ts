// web-app/src/services/addressService.ts
import { apiClient, ApiResponse } from '../api/apiService';

export interface Address {
  id: number;
  full_name: string;
  phone_number: string;
  address_line_1: string;
  address_line_2?: string | null;
  city: string;
  state?: string | null;
  postal_code?: string | null;
  country: string;
  is_default: boolean;
  address_type: 'shipping' | 'billing';
  created_at?: string;
  updated_at?: string;
}

export interface AddressPayload {
  full_name: string;
  phone_number: string;
  address_line_1: string;
  address_line_2?: string;
  city: string;
  state?: string;
  postal_code?: string;
  country: string;
  is_default?: boolean;
  address_type?: 'shipping' | 'billing';
}

class AddressService {
  async getAddresses(addressType?: 'shipping' | 'billing'): Promise<ApiResponse<Address[]>> {
    const params: Record<string, string> = {};
    if (addressType) params.address_type = addressType;

    const res = await apiClient.get<ApiResponse<Address[]>>('/addresses', { params });
    return res.data;
  }

  async getAddress(id: number): Promise<ApiResponse<Address>> {
    const res = await apiClient.get<ApiResponse<Address>>(`/addresses/${id}`);
    return res.data;
  }

  async createAddress(payload: AddressPayload): Promise<ApiResponse<Address>> {
    const res = await apiClient.post<ApiResponse<Address>>('/addresses', { address: payload });
    return res.data;
  }

  async updateAddress(id: number, payload: Partial<AddressPayload>): Promise<ApiResponse<Address>> {
    const res = await apiClient.patch<ApiResponse<Address>>(`/addresses/${id}`, { address: payload });
    return res.data;
  }

  async deleteAddress(id: number): Promise<ApiResponse<null>> {
    const res = await apiClient.delete<ApiResponse<null>>(`/addresses/${id}`);
    return res.data;
  }

  async setDefaultAddress(id: number): Promise<ApiResponse<Address>> {
    const res = await apiClient.patch<ApiResponse<Address>>(`/addresses/${id}/set_default`);
    return res.data;
  }
}

export const addressService = new AddressService();

