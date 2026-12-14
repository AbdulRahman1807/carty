import { useCallback, useMemo } from 'react';
import { keepPreviousData, useQuery } from '@tanstack/react-query';
import { cartService, type CartResponse, type CartSummary } from '../services/cartService';

/**
 * The cart's summary and lines as shown. A signed-in cart arrives priced; a guest's cart lives in
 * the browser, so the server prices it on request and its lines take the store's current price
 * and availability from that answer.
 */
export function useGuestCartPricing(cart: CartResponse | null, isAuthenticated: boolean) {
    // A guest's cart lives in the browser, so the server prices it on request; a signed-in
    // cart arrives with its summary. The last answer stays on screen while the next is asked for.
    const guestLines = isAuthenticated
        ? []
        : (cart?.items ?? [])
            .filter((item) => item.product_variant_id)
            .map((item) => ({ product_variant_id: Number(item.product_variant_id), quantity: item.quantity }));
    const { data: pricedSummary, isError, isFetching, refetch } = useQuery({
        queryKey: ['guest-cart-summary', guestLines],
        // A failure is thrown, so that it is shown as one and not as prices still on their way.
        queryFn: async (): Promise<CartSummary> => {
            const response = await cartService.summary(guestLines);
            if (!response.success || !response.data) throw new Error(response.message || 'The cart could not be priced');
            return response.data;
        },
        enabled: guestLines.length > 0,
        placeholderData: keepPreviousData,
    });
    const guestSummary = guestLines.length > 0 ? pricedSummary ?? null : null;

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

    const pricingFailed = guestLines.length > 0 && isError && !isFetching;
    const retryPricing = useCallback(() => { void refetch(); }, [refetch]);

    return { summary, items, pricingFailed, retryPricing };
}
