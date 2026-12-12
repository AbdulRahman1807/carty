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

/** A variant of a product with option names is named by its choices: "Black / M". */
export const OPTION_SEPARATOR = ' / ';

/** The choices a variant name is made of ("Black / M" is Black, M). */
export const optionValues = (name: string | undefined): string[] =>
    (name ?? '').split(OPTION_SEPARATOR).map((value) => value.trim());

/** A product's sizes laid out as rows of choices, e.g. colours and, for the colour picked, sizes. */
export interface VariantGrid {
    /** What each row is called ("Colour", "Size"). */
    names: [string, string];
    /** The first row's choices, then the second's, each once, in the order the sizes are listed. */
    rows: [string[], string[]];
    /** The size for a pair of choices, if the store sells that pair. */
    find: (first: string, second: string) => ProductVariant | undefined;
}

/**
 * The picker's rows for a product with two option names, or null when the sizes can't be laid
 * out that way (then the page lists them as they are): no option names, a size not named by two
 * choices, or two sizes making the same choice. The server checks this when the store saves.
 */
export function variantGrid(variants: ProductVariant[] | undefined, optionNames: string[] | undefined): VariantGrid | null {
    if (!optionNames || optionNames.length !== 2) return null;
    const active = activeVariants(variants);
    if (active.length < 2) return null;

    const pairs = new Map<string, ProductVariant>();
    const rows: [string[], string[]] = [[], []];
    for (const variant of active) {
        const values = optionValues(variant.name);
        if (values.length !== 2 || values.some((value) => value === '')) return null;
        const key = values.map((value) => value.toLowerCase()).join('\u0000');
        if (pairs.has(key)) return null;
        pairs.set(key, variant);
        values.forEach((value, row) => {
            if (!rows[row].some((other) => other.toLowerCase() === value.toLowerCase())) rows[row].push(value);
        });
    }

    return {
        names: [optionNames[0], optionNames[1]],
        rows,
        find: (first, second) => pairs.get(`${first.toLowerCase()}\u0000${second.toLowerCase()}`),
    };
}

/**
 * The size to move to when a choice is clicked: the one with the new choice and the other
 * choice kept, if it is in stock; else the first of that choice in stock; else none. A click on
 * a size (row 1) takes the exact pair even when it is sold out, so the shopper can ask to be
 * emailed when it is back.
 */
export function variantAfterChoice(grid: VariantGrid, row: 0 | 1, choice: string, current: ProductVariant | null): ProductVariant | null {
    const keep = optionValues(current?.name)[row === 0 ? 1 : 0] ?? '';
    const candidate = row === 0 ? grid.find(choice, keep) : grid.find(keep, choice);
    if (candidate && (candidate.stock > 0 || row === 1)) return candidate;
    const others = grid.rows[row === 0 ? 1 : 0];
    for (const other of others) {
        const variant = row === 0 ? grid.find(choice, other) : grid.find(other, choice);
        if (variant && variant.stock > 0) return variant;
    }
    return null;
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

/** The product page's quantity, kept between 1 and the chosen variant's stock. */
export const quantityWithin = (quantity: number, stock: number | undefined): number =>
  Math.max(1, Math.min(quantity, stock ?? 0));

/** What the one list of choices is called: the option's name, when the product has just one. */
export const listHeading = (optionNames: string[] | undefined): string => (optionNames?.length === 1 ? optionNames[0] : 'Options');
