import React, { createContext, useContext, useState, useEffect, useCallback, useMemo, useRef } from 'react';
import { cartService, CartResponse, CartItem, CartMergePayloadItem, CartMergeRejectedItem, type CartSummary } from '../services/cartService';
import { guestCart, GuestCartItem, PendingMigrationRecord } from '../services/guestCart';
import { useAuth } from './AuthContext';
import { useStorefront } from './StorefrontContext';
import type { Money } from '../lib/money';

interface AddToCartOptions {
    productName?: string;
    variantName?: string;
    price?: Money;
    image?: string;
}

export interface MigrationNotice {
    mergedCount: number;
    rejectedItems: CartMergeRejectedItem[];
}

interface CartContextType {
    cart: CartResponse | null;
    items: CartItem[];
    itemCount: number;
    /**
     * The cart's totals as priced by the server (subtotal, estimated shipping and GST, total,
     * free-shipping progress). Pages show these; the browser does no money arithmetic.
     * null while a guest cart is being priced, or when the cart is empty.
     */
    summary: CartSummary | null;
    isLoading: boolean;
    error: string | null;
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

const CartContext = createContext<CartContextType | undefined>(undefined);

export function CartProvider({ children }: { children: React.ReactNode }) {
    const { isAuthenticated } = useAuth();
    const { tenantSlug } = useStorefront();
    const [cart, setCart] = useState<CartResponse | null>(null);
    const [isLoading, setIsLoading] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const [migrationNotice, setMigrationNotice] = useState<MigrationNotice | null>(null);
    const [isMigrationPending, setIsMigrationPending] = useState<boolean>(() => guestCart.hasPendingMigration(tenantSlug));
    const isMigratingRef = useRef(false);
    const [guestSummary, setGuestSummary] = useState<CartSummary | null>(null);
    const guestSummaryRequest = useRef(0);

    const clearCart = useCallback(() => {
        setCart(null);
        if (!isAuthenticated) {
            guestCart.clear(tenantSlug);
            setIsMigrationPending(false);
        }
    }, [isAuthenticated, tenantSlug]);

    // After an order is PAID: signed-in carts were already updated by the server when the payment
    // was confirmed, so just reload; guest carts live in this browser and drop the purchased items.
    const removePurchasedItems = useCallback(async (orderNumber: string, purchased: { product_variant_id?: number | null; quantity: number }[]) => {
        if (!isAuthenticated) {
            setCart(guestCart.removePurchased(orderNumber, purchased, tenantSlug));
            return;
        }
        try {
            const response = await cartService.getCart();
            if (response.success && response.data) setCart(response.data);
        } catch {
            // The cart reloads on the next visit; nothing to do here.
        }
    }, [isAuthenticated, tenantSlug]);

    const dismissMigrationNotice = useCallback(() => {
        guestCart.clearNotice(tenantSlug);
        setMigrationNotice(null);
    }, [tenantSlug]);

    const clearRejectedGuestItems = useCallback(() => {
        guestCart.clear(tenantSlug);
        setMigrationNotice(null);
        setIsMigrationPending(false);
    }, [tenantSlug]);

    const refreshCart = useCallback(async () => {
        if (!isAuthenticated) {
            setCart(guestCart.getCart(tenantSlug));
            return;
        }

        try {
            const response = await cartService.getCart();
            if (response.success && response.data) {
                setCart(response.data);
                setError(null);
            } else {
                console.error('Failed to get cart:', response.message);
            }
        } catch (err) {
            console.error('Failed to fetch cart:', err);
        }
    }, [isAuthenticated, tenantSlug]);

    const migrateGuestCart = useCallback(async (isExplicitRetry = false) => {
        if (!isAuthenticated || isMigratingRef.current) {
            return;
        }

        const guest = guestCart.getCart(tenantSlug);
        const pending = guestCart.getPendingMigration(tenantSlug);

        let migrationId: string;
        let payloadItems: CartMergePayloadItem[];
        let effectiveExplicitRetry = isExplicitRetry;

        if (pending && pending.migration_id && pending.items?.length > 0) {
            // Ambiguous failure recovery: resend exact original migration ID and payload
            migrationId = pending.migration_id;
            payloadItems = pending.items;
            effectiveExplicitRetry = pending.is_explicit_retry ?? isExplicitRetry;
        } else {
            if (!guest.items || guest.items.length === 0) {
                return;
            }

            if (isExplicitRetry) {
                // Explicit retry: submit all residual quantities under a fresh migration ID
                guestCart.clearMigrationId(tenantSlug);
                guestCart.clearPendingMigration(tenantSlug);

                migrationId = guestCart.getMigrationId(tenantSlug);
                payloadItems = guest.items.map((item) => ({
                    product_id: Number(item.product_id),
                    product_variant_id: Number(item.product_variant_id || 0),
                    quantity: Number(item.quantity),
                }));
            } else {
                // Automatic migration: submit only fresh additions (quantity - attempted_quantity)
                payloadItems = guest.items
                    .map((item) => {
                        const freshQty = item.quantity - ((item as GuestCartItem).attempted_quantity || 0);
                        return {
                            product_id: Number(item.product_id),
                            product_variant_id: Number(item.product_variant_id || 0),
                            quantity: Math.max(0, freshQty),
                        };
                    })
                    .filter((item) => item.quantity > 0);

                if (payloadItems.length === 0) {
                    return;
                }

                migrationId = guestCart.getMigrationId(tenantSlug);
            }

            // Persist pending migration record before network dispatch
            guestCart.setPendingMigration(
                {
                    migration_id: migrationId,
                    items: payloadItems,
                    created_at: Date.now(),
                    is_explicit_retry: isExplicitRetry,
                },
                tenantSlug
            );
        }

        isMigratingRef.current = true;
        setIsMigrationPending(true);
        setIsLoading(true);

        try {
            const response = await cartService.mergeCart(migrationId, payloadItems);
            if (response.success && response.data?.cart) {
                setCart(response.data.cart);
                setError(null);

                const rejected = response.data.rejected_items || [];
                const merged = response.data.merged_items || [];

                const pendingRecord: PendingMigrationRecord = {
                    migration_id: migrationId,
                    items: payloadItems,
                    created_at: pending?.created_at || Date.now(),
                    is_explicit_retry: effectiveExplicitRetry,
                };

                const reconciledGuest = guestCart.reconcileMigrationResult(
                    pendingRecord,
                    {
                        cart: response.data.cart,
                        merged_items: merged,
                        rejected_items: rejected,
                    },
                    tenantSlug
                );

                if (rejected.length > 0 && reconciledGuest.items.length > 0) {
                    const notice: MigrationNotice = {
                        mergedCount: merged.length,
                        rejectedItems: rejected,
                    };
                    setMigrationNotice(notice);
                    guestCart.setNotice(notice, tenantSlug);
                } else {
                    setMigrationNotice(null);
                    guestCart.clearNotice(tenantSlug);
                }
            } else {
                console.error('Failed to merge guest cart:', response.message || response.error);
                await refreshCart();
            }
        } catch (err: any) {
            // Ambiguous failure: retain migration ID and pending payload for idempotent retry
            console.error('Error during guest cart migration:', err);
            await refreshCart();
        } finally {
            setIsLoading(false);
            isMigratingRef.current = false;
            setIsMigrationPending(guestCart.hasPendingMigration(tenantSlug));
        }
    }, [isAuthenticated, tenantSlug, refreshCart]);

    const retryMigration = useCallback(async () => {
        await migrateGuestCart(true);
    }, [migrateGuestCart]);

    // Initial fetch, auth state changes, and tenant changes
    useEffect(() => {
        setIsMigrationPending(guestCart.hasPendingMigration(tenantSlug));

        if (isAuthenticated) {
            const guest = guestCart.getCart(tenantSlug);
            const pending = guestCart.getPendingMigration(tenantSlug);

            // Restore and synchronize persistent migration notice
            const savedNotice = guestCart.getNotice(tenantSlug);
            if (savedNotice && guest.items.length > 0) {
                const validRejected = savedNotice.rejectedItems.filter((rej) =>
                    guest.items.some(
                        (it) =>
                            Number(it.product_id) === Number(rej.product_id) &&
                            Number(it.product_variant_id || 0) === Number(rej.product_variant_id || 0)
                    )
                );
                if (validRejected.length > 0) {
                    setMigrationNotice({
                        mergedCount: savedNotice.mergedCount,
                        rejectedItems: validRejected,
                    });
                } else {
                    guestCart.clearNotice(tenantSlug);
                    setMigrationNotice(null);
                }
            } else {
                guestCart.clearNotice(tenantSlug);
                setMigrationNotice(null);
            }

            // Retry ambiguous pending migration immediately if present
            if (pending && pending.migration_id) {
                migrateGuestCart(false);
                return;
            }

            // Only auto-migrate fresh unattempted quantities (quantity - attempted_quantity > 0)
            const hasUnattempted = guest.items.some((item) => {
                const fresh = item.quantity - ((item as GuestCartItem).attempted_quantity || 0);
                return fresh > 0;
            });

            if (hasUnattempted) {
                migrateGuestCart(false);
            } else {
                setIsLoading(true);
                refreshCart().finally(() => setIsLoading(false));
            }
        } else {
            setCart(guestCart.getCart(tenantSlug));
            setError(null);
            setMigrationNotice(null);
        }
    }, [isAuthenticated, tenantSlug, migrateGuestCart, refreshCart]);


    const addToCart = async (
        productId: string | number,
        quantity: number,
        variantId?: string | number,
        options?: AddToCartOptions
    ) => {
        if (!variantId) {
            const msg = 'Please select a variant before adding this item to cart';
            setError(msg);
            throw new Error(msg);
        }

        if (!isAuthenticated) {
            const response = guestCart.addItem({
                productId,
                productVariantId: variantId,
                quantity,
                productName: options?.productName,
                variantName: options?.variantName,
                price: options?.price,
                image: options?.image,
            }, tenantSlug);
            setCart(response);
            setError(null);
            return;
        }
        setIsLoading(true);
        try {
            const response = await cartService.addItem(productId, quantity, variantId);
            if (response.success && response.data) {
                setCart(response.data);
                setError(null);
            } else {
                throw new Error(
                    typeof response.message === 'string'
                        ? response.message
                        : typeof response.error === 'string'
                            ? response.error
                            : 'Failed to add item'
                );
            }
        } catch (err: any) {
            const msg = err?.message || 'Failed to add item to cart';
            setError(msg);
            throw new Error(msg);
        } finally {
            setIsLoading(false);
        }
    };

    const updateQuantity = async (itemId: number, quantity: number) => {
        if (quantity < 1) return;

        const currentItem = (cart?.items || []).find((item, index) =>
            item.id === itemId || index + 1 === itemId
        );
        const currentQty = currentItem?.quantity ?? 0;

        if (quantity < currentQty && (isMigrationPending || guestCart.hasPendingMigration(tenantSlug) || isMigratingRef.current)) {
            const msg = 'Cannot decrease item quantity while cart migration is pending synchronization';
            setError(msg);
            throw new Error(msg);
        }

        if (!isAuthenticated) {
            const response = guestCart.updateItem(itemId, quantity, tenantSlug);
            setCart(response);
            setError(null);
            return;
        }

        setIsLoading(true);

        try {
            const response = await cartService.updateItem(itemId, quantity);

            if (response.success && response.data) {
                setCart(response.data);
                setError(null);
            } else {
                const msg = response.message || 'Failed to update quantity';
                setError(msg);
                throw new Error(msg);
            }
        } catch (err: any) {
            const msg = err?.message || err?.response?.data?.error || 'Failed to update quantity';
            setError(msg);
            throw new Error(msg);
        } finally {
            setIsLoading(false);
        }
    };

    const removeFromCart = async (itemId: number) => {
        if (isMigrationPending || guestCart.hasPendingMigration(tenantSlug) || isMigratingRef.current) {
            const msg = 'Cannot remove items while cart migration is pending synchronization';
            setError(msg);
            throw new Error(msg);
        }

        if (!isAuthenticated) {
            const response = guestCart.removeItem(itemId, tenantSlug);
            setCart(response);
            setError(null);
            return;
        }

        setIsLoading(true);
        try {
            const response = await cartService.removeItem(itemId);
            if (response.success && response.data) {
                setCart(response.data);
                setError(null);
            } else {
                const msg = response.message || 'Failed to remove item';
                setError(msg);
                throw new Error(msg);
            }
        } catch (err: any) {
            const msg = err?.message || err?.response?.data?.error || 'Failed to remove item';
            setError(msg);
            throw new Error(msg);
        } finally {
            setIsLoading(false);
        }
    };

    // A guest's cart lives in the browser, so the server prices it on request; a signed-in
    // cart arrives with its summary. Only the latest request's answer is kept.
    const guestLinesKey = !isAuthenticated
        ? JSON.stringify((cart?.items ?? []).map((item) => [item.product_variant_id, item.quantity]))
        : '';
    useEffect(() => {
        if (isAuthenticated) return;
        const lines = (JSON.parse(guestLinesKey || '[]') as [number | undefined, number][])
            .filter(([variantId]) => variantId)
            .map(([variantId, quantity]) => ({ product_variant_id: Number(variantId), quantity }));
        const request = ++guestSummaryRequest.current;
        if (lines.length === 0) {
            setGuestSummary(null);
            return;
        }
        cartService.summary(lines)
            .then((response) => {
                if (request === guestSummaryRequest.current && response.success && response.data) setGuestSummary(response.data);
            })
            .catch(() => {
                if (request === guestSummaryRequest.current) setGuestSummary(null);
            });
    }, [isAuthenticated, guestLinesKey]);

    const summary = isAuthenticated ? cart?.summary ?? null : guestSummary;

    // Guest lines show the store's current price and availability from the summary, not the
    // price saved in the browser when the item was added.
    const items = useMemo(() => {
        const list = cart?.items || [];
        if (isAuthenticated || !guestSummary) return list;
        const byVariant = new Map(guestSummary.lines.map((line) => [line.product_variant_id, line]));
        return list.map((item) => {
            const line = item.product_variant_id ? byVariant.get(item.product_variant_id) : undefined;
            if (!line) return item;
            return {
                ...item,
                price: line.price ?? item.price,
                total: line.total ?? item.total,
                is_available: line.available,
                unavailable_reason: line.available ? undefined : 'This item is no longer available',
            };
        });
    }, [cart, isAuthenticated, guestSummary]);
    const itemCount = items.reduce((acc, item) => acc + item.quantity, 0);

    return (
        <CartContext.Provider
            value={{
                cart,
                items,
                itemCount,
                summary,
                isLoading,
                error,
                migrationNotice,
                isMigrationPending,
                addToCart,
                updateQuantity,
                removeFromCart,
                refreshCart,
                clearCart,
                removePurchasedItems,
                dismissMigrationNotice,
                retryMigration,
                clearRejectedGuestItems,
            }}
        >
            {children}
        </CartContext.Provider>
    );
}

export function useCart() {
    const context = useContext(CartContext);
    if (context === undefined) {
        throw new Error('useCart must be used within a CartProvider');
    }
    return context;
}
