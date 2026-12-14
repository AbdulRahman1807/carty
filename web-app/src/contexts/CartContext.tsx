import React, { useState, useEffect, useCallback, useRef } from 'react';
import { CartContext, type AddToCartOptions, type MigrationNotice } from './useCart';
import { cartService, CartResponse } from '../services/cartService';
import { useGuestCartPricing } from './useGuestCartPricing';
import { guestCart, GuestCartItem, PendingMigrationRecord } from '../services/guestCart';
import { useAuth } from './useAuth';
import { useStorefront } from './useStorefront';
import { apiErrorMessage } from '../utils/apiError';

export function CartProvider({ children }: { children: React.ReactNode }) {
    const { isAuthenticated } = useAuth();
    const { storeSlug } = useStorefront();
    const [cart, setCart] = useState<CartResponse | null>(null);
    const [isLoading, setIsLoading] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const [migrationNotice, setMigrationNotice] = useState<MigrationNotice | null>(null);
    const [loadError, setLoadError] = useState<string | null>(null);
    const [syncFailed, setSyncFailed] = useState(false);
    const [isMigrationPending, setIsMigrationPending] = useState<boolean>(() => guestCart.hasPendingMigration(storeSlug));
    const isMigratingRef = useRef(false);

    const clearCart = useCallback(() => {
        setCart(null);
        if (!isAuthenticated) {
            guestCart.clear(storeSlug);
            setIsMigrationPending(false);
        }
    }, [isAuthenticated, storeSlug]);

    // After an order is PAID: signed-in carts were already updated by the server when the payment
    // was confirmed, so just reload; guest carts live in this browser and drop the purchased items.
    const removePurchasedItems = useCallback(async (orderNumber: string, purchased: { product_variant_id?: number | null; quantity: number }[]) => {
        if (!isAuthenticated) {
            setCart(guestCart.removePurchased(orderNumber, purchased, storeSlug));
            return;
        }
        try {
            const response = await cartService.getCart();
            if (response.success && response.data) setCart(response.data);
        } catch {
            // The cart reloads on the next visit; nothing to do here.
        }
    }, [isAuthenticated, storeSlug]);

    const dismissMigrationNotice = useCallback(() => {
        guestCart.clearNotice(storeSlug);
        setMigrationNotice(null);
    }, [storeSlug]);

    const clearRejectedGuestItems = useCallback(() => {
        guestCart.clear(storeSlug);
        setMigrationNotice(null);
        setIsMigrationPending(false);
        setSyncFailed(false);
    }, [storeSlug]);

    const refreshCart = useCallback(async () => {
        if (!isAuthenticated) {
            setCart(guestCart.getCart(storeSlug));
            return;
        }

        try {
            const response = await cartService.getCart();
            if (response.success && response.data) {
                setCart(response.data);
                setError(null);
                setLoadError(null);
            } else {
                setLoadError(response.message || 'Your cart couldn’t be loaded.');
            }
        } catch (err) {
            setLoadError(apiErrorMessage(err, 'Your cart couldn’t be loaded.'));
        }
    }, [isAuthenticated, storeSlug]);

    const migrateGuestCart = useCallback(async (isExplicitRetry = false) => {
        if (!isAuthenticated || isMigratingRef.current) {
            return;
        }

        const prepared = guestCart.prepareMigration(isExplicitRetry, storeSlug);
        if (!prepared) {
            return;
        }
        const { migrationId, payloadItems, isExplicitRetry: effectiveExplicitRetry, pending } = prepared;

        isMigratingRef.current = true;
        setSyncFailed(false);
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
                    storeSlug
                );

                if (rejected.length > 0 && reconciledGuest.items.length > 0) {
                    const notice: MigrationNotice = {
                        mergedCount: merged.length,
                        rejectedItems: rejected,
                    };
                    setMigrationNotice(notice);
                    guestCart.setNotice(notice, storeSlug);
                } else {
                    setMigrationNotice(null);
                    guestCart.clearNotice(storeSlug);
                }
            } else {
                console.error('Failed to merge guest cart:', response.message || response.error);
                setSyncFailed(true);
                await refreshCart();
            }
        } catch (err: unknown) {
            // Ambiguous failure: retain migration ID and pending payload for idempotent retry
            console.error('Error during guest cart migration:', err);
            setSyncFailed(true);
            await refreshCart();
        } finally {
            setIsLoading(false);
            isMigratingRef.current = false;
            setIsMigrationPending(guestCart.hasPendingMigration(storeSlug));
        }
    }, [isAuthenticated, storeSlug, refreshCart]);

    const retryMigration = useCallback(async () => {
        await migrateGuestCart(true);
    }, [migrateGuestCart]);

    // Initial fetch, auth state changes, and tenant changes
    useEffect(() => {
        // Keeping the cart in step with sign-in and the store is what this effect is for: the guest
        // cart lives in browser storage (unreadable while server-rendering) and the merge/refresh are
        // async calls, so neither deriving during render nor a query fits without rewriting the cart.
        // eslint-disable-next-line react-hooks/set-state-in-effect
        setIsMigrationPending(guestCart.hasPendingMigration(storeSlug));

        if (isAuthenticated) {
            const guest = guestCart.getCart(storeSlug);
            const pending = guestCart.getPendingMigration(storeSlug);

            // Restore and synchronize persistent migration notice
            setMigrationNotice(guestCart.restoreNotice(storeSlug));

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
            setCart(guestCart.getCart(storeSlug));
            setError(null);
            setLoadError(null);
            setSyncFailed(false);
            setMigrationNotice(null);
        }
    }, [isAuthenticated, storeSlug, migrateGuestCart, refreshCart]);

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
            }, storeSlug);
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
        } catch (err: unknown) {
            const msg = apiErrorMessage(err, 'Failed to add item to cart');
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

        if (quantity < currentQty && (isMigrationPending || guestCart.hasPendingMigration(storeSlug) || isMigratingRef.current)) {
            const msg = 'Cannot decrease item quantity while cart migration is pending synchronization';
            setError(msg);
            throw new Error(msg);
        }

        if (!isAuthenticated) {
            const response = guestCart.updateItem(itemId, quantity, storeSlug);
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
        } catch (err: unknown) {
            const msg = apiErrorMessage(err, 'Failed to update quantity');
            setError(msg);
            throw new Error(msg);
        } finally {
            setIsLoading(false);
        }
    };

    const removeFromCart = async (itemId: number) => {
        if (isMigrationPending || guestCart.hasPendingMigration(storeSlug) || isMigratingRef.current) {
            const msg = 'Cannot remove items while cart migration is pending synchronization';
            setError(msg);
            throw new Error(msg);
        }

        if (!isAuthenticated) {
            const response = guestCart.removeItem(itemId, storeSlug);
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
        } catch (err: unknown) {
            const msg = apiErrorMessage(err, 'Failed to remove item');
            setError(msg);
            throw new Error(msg);
        } finally {
            setIsLoading(false);
        }
    };

    const { summary, items, pricingFailed, retryPricing } = useGuestCartPricing(cart, isAuthenticated);
    const itemCount = items.reduce((acc, item) => acc + item.quantity, 0);

    return (
        <CartContext.Provider
            value={{
                cart,
                items,
                itemCount,
                summary,
                pricingFailed,
                retryPricing,
                isLoading,
                error,
                loadError,
                syncFailed,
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
