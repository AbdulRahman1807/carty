import type { Product, ProductVariant } from '../types/product';
import { toPaise, type Money } from './money';

/** What a product card offers, from the product's sizes (variants). */
export interface CardOffer {
    /** The lowest price a shopper can pay now: among the sizes in stock, or all sizes if none is. */
    price: Money;
    /** The sizes it counts have different prices, so the card says "From". */
    hasRange: boolean;
    /** Any size is in stock. */
    inStock: boolean;
    /** The one variant to add straight from the card; null when the shopper has a choice to make. */
    quickAddVariant: ProductVariant | null;
    /** The MRP of the size whose price the card shows, if the store set one. */
    mrp: Money | null;
}

/** What the MRP beside a price shows: the MRP struck through and the whole percent off. */
export interface MrpDiscount {
    mrp: Money;
    /** Rounded down, so the discount is never overstated; 0 when it's under 1%. */
    percentOff: number;
}

/** The MRP to show beside a price, or null when there's none or it isn't above the price. */
export function mrpDiscount(price: Money, mrp: Money | null | undefined): MrpDiscount | null {
    if (mrp === null || mrp === undefined || mrp === '') return null;
    const mrpPaise = toPaise(mrp);
    const pricePaise = toPaise(price);
    if (mrpPaise <= pricePaise || mrpPaise <= 0) return null;
    return { mrp, percentOff: Math.floor(((mrpPaise - pricePaise) * 100) / mrpPaise) };
}

/** Sizes a shopper can choose: switched-off ones (is_active false) don't count. */
export const activeVariants = (variants: ProductVariant[] | undefined): ProductVariant[] =>
    (variants ?? []).filter((variant) => variant.is_active !== false);

/** The size a product page starts on: the cheapest one in stock, or the cheapest of all if none is. */
export function defaultVariant(variants: ProductVariant[] | undefined): ProductVariant | null {
    const active = activeVariants(variants);
    const inStock = active.filter((variant) => variant.stock > 0);
    const pool = inStock.length > 0 ? inStock : active;
    return [...pool].sort((a, b) => toPaise(a.price) - toPaise(b.price))[0] ?? null;
}

export function cardOffer(product: Pick<Product, 'variants' | 'price'>): CardOffer {
    const active = activeVariants(product.variants);
    if (active.length === 0) {
        return { price: product.price ?? 0, hasRange: false, inStock: false, quickAddVariant: null, mrp: null };
    }

    const inStock = active.filter((variant) => variant.stock > 0);
    const counted = inStock.length > 0 ? inStock : active;
    const prices = counted.map((variant) => toPaise(variant.price));
    const lowest = counted[prices.indexOf(Math.min(...prices))];

    return {
        price: lowest.price,
        hasRange: new Set(prices).size > 1,
        inStock: inStock.length > 0,
        // One size means nothing to choose; with several, the product page is where to pick.
        quickAddVariant: active.length === 1 && inStock.length === 1 ? active[0] : null,
        mrp: lowest.mrp ?? null,
    };
}
