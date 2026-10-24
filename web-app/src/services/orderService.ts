import api from '../api/apiService';

export interface PlaceOrderPayload {
  order: {
    tax: number;
    shipping_fee: number;
    shipping_address?: {
      full_name: string;
      email: string;
      phone: string;
      address: string;
      city: string;
      state: string;
      zip_code: string;
    };
  };
  items: {
    product_id: number;
    product_variant_id: number;
    quantity: number;
  }[];
}

export const orderService = {
  placeOrder(payload: PlaceOrderPayload) {
    return api({
      url: '/orders',
      method: 'post',
      data: payload,
    });
  },

  getOrders() {
    return api({
      url: '/orders',
      method: 'get',
    });
  },

  getOrder(orderId: number | string, guestToken?: string) {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    return api({
      url: `/orders/${orderId}`,
      method: 'get',
      headers,
    });
  },

  cancelOrder(orderId: number, guestToken?: string) {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    return api({
      url: `/orders/${orderId}/cancel`,
      method: 'patch',
      data: guestToken ? { guest_token: guestToken } : undefined,
      headers,
    });
  }
};