import { useEffect, useMemo, useRef, useState } from 'react';
import { cartService, type CartResponse, type CartSummary } from '../services/cartService';

/**
 * The cart's summary and lines as shown. A signed-in cart arrives priced; a guest's cart lives in
 * the browser, so the server prices it on request and its lines take the store's current price
 * and availability from that answer.
 */
export function useGuestCartPricing(cart: CartResponse | null, isAuthenticated: boolean) {
    const [guestSummary, setGuestSummary] = useState<CartSummary | null>(null);
    const guestSummaryRequest = useRef(0);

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

    return { summary, items };
}
