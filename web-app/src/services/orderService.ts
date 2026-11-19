import api from '../api/apiService';

/** How the customer pays: online through Razorpay, or in cash to the courier. */
export type PaymentMethod = 'online' | 'cash_on_delivery';

/** Whether an order may be paid in cash on delivery, and if not, why (from the order preview). */
export interface CashOnDeliveryAvailability {
  available: boolean;
  reason: string | null;
}

export interface PlaceOrderPayload {
  order: {
    /** The total the customer saw, as a decimal string; the server refuses the order if its own total differs. */
    expected_total?: string;
    payment_method?: PaymentMethod;
    address_id?: number;
    shipping_address?: {
      full_name: string;
      email: string;
      phone: string;
      address: string;
      city: string;
      state: string;
      zip_code: string;
      country?: string;
    };
  };
  items: {
    product_id: number;
    product_variant_id: number;
    quantity: number;
  }[];
}

export interface PreviewOrderPayload {
  address_id?: number;
  items: {
    product_id: number;
    product_variant_id?: number;
    quantity: number;
  }[];
  shipping_address?: {
    full_name?: string;
    email?: string;
    phone?: string;
    address?: string;
    city?: string;
    state?: string;
    zip_code?: string;
    country?: string;
  };
  coupon_code?: string;
}

export const orderService = {
  previewOrder(payload: PreviewOrderPayload) {
    return api({
      url: '/orders/preview',
      method: 'post',
      data: payload,
    });
  },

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