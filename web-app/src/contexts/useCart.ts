import { createContext, useContext } from 'react';
import type { CartResponse, CartItem, CartMergeRejectedItem, CartSummary } from '../services/cartService';
import type { Money } from '../lib/money';

export interface AddToCartOptions {
    productName?: string;
    variantName?: string;
    price?: Money;
    image?: string;
}

export interface MigrationNotice {
    mergedCount: number;
    rejectedItems: CartMergeRejectedItem[];
}

/** The shopper's cart, signed in or as a guest (CartProvider). */
export interface CartContextType {
    cart: CartResponse | null;
    items: CartItem[];
    itemCount: number;
    /**
     * The cart's totals as priced by the server (subtotal, estimated shipping and GST, total,
     * free-shipping progress). Pages show these; the browser does no money arithmetic.
     * null while a guest cart is being priced, or when the cart is empty.
     */
    summary: CartSummary | null;
    /** A guest cart couldn't be priced; retryPricing asks again. */
    pricingFailed: boolean;
    retryPricing: () => void;
    isLoading: boolean;
    error: string | null;
    /** The signed-in cart couldn't be read, so what is shown isn't known to be the whole cart. */
    loadError: string | null;
    /** The guest items couldn't be added to the account; retryMigration or clearRejectedGuestItems. */
    syncFailed: boolean;
    migrationNotice: MigrationNotice | null;
    isMigrationPending: boolean;
    addToCart: (productId: string | number, quantity: number, variantId?: string | number, options?: AddToCartOptions) => Promise<void>;
    updateQuantity: (itemId: number, quantity: number) => Promise<void>;
    removeFromCart: (itemId: number) => Promise<void>;
    refreshCart: () => Promise<void>;
    clearCart: () => void;
    removePurchasedItems: (orderNumber: string, purchased: { product_variant_id?: number | null; quantity: number }[]) => Promise<void>;
    dismissMigrationNotice: () => void;
    retryMigration: () => Promise<void>;
    clearRejectedGuestItems: () => void;
}

export const CartContext = createContext<CartContextType | undefined>(undefined);

export function useCart() {
    const context = useContext(CartContext);
    if (context === undefined) {
        throw new Error('useCart must be used within a CartProvider');
    }
    return context;
}
