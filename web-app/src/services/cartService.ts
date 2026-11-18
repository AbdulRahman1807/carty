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

export interface CartResponse {
    id: number;
    items: CartItem[];
    has_price_changes?: boolean;
    has_unavailable_items?: boolean;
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

    acknowledgePrices: () =>
        apiService.post<CartResponse>('/cart/acknowledge_prices'),
};
