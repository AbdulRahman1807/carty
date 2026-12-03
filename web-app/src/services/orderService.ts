import api from '../api/apiService';
import type { Order } from '../api/order';
import type { Money } from '../lib/money';
import { filenameFrom } from '../utils/download';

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
    /** A discount code the customer applied at checkout. */
    coupon_code?: string;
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

/** One priced line of a quote. */
export interface QuoteItem {
  product_id: number;
  product_variant_id: number;
  product_name: string;
  variant_name?: string;
  quantity: number;
  price: Money;
  total: Money;
}

/** The server's price for a cart and delivery address (POST /orders/preview). */
export interface OrderQuote {
  subtotal: Money;
  discount?: Money;
  shipping_fee: Money;
  tax: Money;
  tax_inclusive?: boolean;
  total: Money;
  serviceable?: boolean;
  error_message?: string | null;
  items?: QuoteItem[];
  logistics_tier?: string;
  estimated_delivery_days?: string;
  estimated_delivery_label?: string;
  cash_on_delivery?: CashOnDeliveryAvailability;
}

/** A placed order; a guest's comes with the token that lets them view it. */
export type PlacedOrder = Order & { guest_token?: string };

export interface OrderList {
  data: Order[];
  meta: { current_page: number; per_page: number; total_pages: number; total_count: number };
}

export const orderService = {
  previewOrder(payload: PreviewOrderPayload) {
    return api<OrderQuote>({
      url: '/orders/preview',
      method: 'post',
      data: payload,
    });
  },

  placeOrder(payload: PlaceOrderPayload) {
    return api<PlacedOrder>({
      url: '/orders',
      method: 'post',
      data: payload,
    });
  },

  /** The signed-in user's own orders, also for the store team (whose plain /orders is every order). */
  getOrders() {
    return api<OrderList>({
      url: '/orders',
      method: 'get',
      params: { mine: true },
    });
  },

  /** T: the order shape the caller reads (the API's full Order by default). */
  getOrder<T = Order>(orderId: number | string, guestToken?: string) {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    return api<T>({
      url: `/orders/${orderId}`,
      method: 'get',
      headers,
    });
  },

  /**
   * Finds a guest order by its number and the email or phone used at checkout, and returns a
   * token that opens it (getOrder's guestToken). A mismatch is a 404 with the same message
   * whatever was wrong; an order placed with an account is a 403 (sign in instead).
   */
  async lookupOrder(orderNumber: string, contact: string): Promise<{ order_number: string; guest_token: string }> {
    const res = await api<{ order_number: string; guest_token: string }>({
      url: '/orders/lookup',
      method: 'post',
      data: { order_number: orderNumber, contact },
    });
    if (!res.data) throw new Error('The order lookup came back empty');
    return res.data;
  },

  /** The order's GST tax invoice as a PDF (once it is issued: when paid, or shipped for cash on delivery). */
  async downloadInvoice(orderId: number | string, guestToken?: string): Promise<{ blob: Blob; filename: string }> {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    const res = await api<Blob>({ url: `/orders/${orderId}/invoice`, method: 'get', headers, responseType: 'blob' });
    if (!res.data) throw new Error('The invoice came back empty');
    return { blob: res.data, filename: filenameFrom(res.headers?.['content-disposition'], 'invoice.pdf') };
  },

  /** One of the order's GST credit notes as a PDF. */
  async downloadCreditNote(orderId: number | string, creditNoteId: number, guestToken?: string): Promise<{ blob: Blob; filename: string }> {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    const res = await api<Blob>({ url: `/orders/${orderId}/credit_notes/${creditNoteId}`, method: 'get', headers, responseType: 'blob' });
    if (!res.data) throw new Error('The credit note came back empty');
    return { blob: res.data, filename: filenameFrom(res.headers?.['content-disposition'], 'credit-note.pdf') };
  },

  cancelOrder(orderId: number, guestToken?: string) {
    const headers: Record<string, string> = {};
    if (guestToken) {
      headers['X-Guest-Order-Token'] = guestToken;
    }
    return api<Order>({
      url: `/orders/${orderId}/cancel`,
      method: 'patch',
      data: guestToken ? { guest_token: guestToken } : undefined,
      headers,
    });
  }
};