import type { CartItem, CartResponse, CartSummary } from '../services/cartService';
import { toPaise } from './money';

// The cart page's rules (pages/Cart). Every amount is the server's (CartSummary); shipping and GST
// are estimates until checkout knows the delivery address. Nothing is added up in the browser.

export interface FreeShippingStatus {
  /** The store offers free shipping above a subtotal. */
  offersFreeShipping: boolean;
  qualifiesForFreeShipping: boolean;
  /** How far the subtotal is towards the threshold, 0-100 (100 when there is none). */
  progress: number;
}

export function freeShippingStatus(summary: CartSummary | null): FreeShippingStatus {
  const offersFreeShipping = summary?.free_shipping_threshold != null;
  return {
    offersFreeShipping,
    qualifiesForFreeShipping: offersFreeShipping && toPaise(summary?.free_shipping_remaining) === 0,
    progress: offersFreeShipping
      ? Math.min((toPaise(summary?.subtotal) / toPaise(summary?.free_shipping_threshold)) * 100, 100)
      : 100,
  };
}

/** What stops checkout: lines that can't be bought, or prices that changed and weren't accepted. */
export function checkoutBlockers(cart: CartResponse | null, items: CartItem[]) {
  return {
    hasUnavailableItems: Boolean(cart?.has_unavailable_items || items.some(i => i.is_available === false)),
    hasPriceChanges: Boolean(cart?.has_price_changes || items.some(i => i.price_changed)),
  };
}
