import { apiService } from '../api/apiService';

export interface CartItem {
    id: number;
    product_id: number;
    product_variant_id?: number;
    product_name: string;
    variant_name?: string;
    quantity: number;
    /** Rupees as an exact decimal string ("1899.5"); see lib/money. */
    price: string;
    total: string;
    image?: string;
    price_changed?: boolean;
    previous_price?: string | null;
    is_available?: boolean;
    unavailable_reason?: string;
}

export interface CartSummaryLine {
    product_variant_id: number;
    quantity: number;
    /** The store's current price; null when the product no longer exists. */
    price: string | null;
    total: string | null;
    available: boolean;
}

/**
 * The cart's totals, priced by the server (CartSummary): the browser shows these and does no
 * money arithmetic. Shipping and GST are estimates until checkout knows the delivery address.
 * Amounts are exact decimal strings (see lib/money).
 */
export interface CartSummary {
    estimated: true;
    lines: CartSummaryLine[];
    subtotal: string;
    shipping_fee: string;
    tax: string;
    tax_inclusive: boolean;
    total: string;
    /** null when the store offers no free shipping. */
    free_shipping_threshold: string | null;
    free_shipping_remaining: string | null;
}

export interface CartResponse {
    id: number;
    items: CartItem[];
    has_price_changes?: boolean;
    has_unavailable_items?: boolean;
    /** Present on carts from the server; guest carts are summarised with cartService.summary. */
    summary?: CartSummary;
}

export interface CartMergePayloadItem {
    product_id: number;
    product_variant_id: number;
    quantity: number;
}

export interface CartMergeRejectedItem {
    product_id: number;
    product_name?: string | null;
    product_variant_id: number;
    variant_name?: string | null;
    requested_quantity?: number;
    unfulfilled_quantity?: number;
    reason: string;
}

export interface CartMergeMergedItem {
    product_id: number;
    product_name?: string | null;
    product_variant_id: number;
    variant_name?: string | null;
    quantity_added: number;
    total_quantity: number;
    adjusted?: boolean;
}

export interface CartMergeResponse {
    cart: CartResponse;
    merged_items: CartMergeMergedItem[];
    rejected_items: CartMergeRejectedItem[];
    is_reused?: boolean;
    migration_id: string;
}

/** What "Buy again" did: what went into the cart, and what didn't (and why). */
export interface ReorderResult {
    cart: CartResponse;
    added: { product_name: string | null; variant_name: string | null; quantity: number }[];
    skipped: { product_name: string | null; variant_name: string | null; reason: string }[];
}

export const cartService = {
    getCart: () => apiService.get<CartResponse>('/cart'),

    addItem: (productId: string | number, quantity: number, variantId?: string | number) =>
        apiService.post<CartResponse>('/cart/add', {
            product_id: productId,
            product_variant_id: variantId,
            quantity,
        }),

    updateItem: (itemId: number, quantity: number) =>
        apiService.put<CartResponse>('/cart/update', { item_id: itemId, quantity }),

    removeItem: (itemId: number) =>
        apiService.delete<CartResponse>(`/cart/remove?item_id=${itemId}`),

    mergeCart: (migrationId: string, items: CartMergePayloadItem[]) =>
        apiService.post<CartMergeResponse>('/cart/merge', {
            migration_id: migrationId,
            items,
        }),

    /** "Buy again": puts an order's products back in the cart, as far as they can still be bought. */
    reorder: (orderId: number) => apiService.post<ReorderResult>('/cart/reorder', { order_id: orderId }),

    acknowledgePrices: () =>
        apiService.post<CartResponse>('/cart/acknowledge_prices'),

    /** Prices a guest cart (kept in the browser) on the server. */
    summary: (items: { product_variant_id: number; quantity: number }[]) =>
        apiService.post<CartSummary>('/cart/summary', { items }),
};
