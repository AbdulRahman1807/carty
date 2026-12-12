/** Listing-page helpers shared by loaders (server) and meta (both sides). */

/** Products per page on listing pages (the API caps per_page anyway). */
export const LISTING_PAGE_SIZE = 24;

export function pageNumber(url: URL): number {
    const page = Number.parseInt(url.searchParams.get('page') ?? '', 10);
    return Number.isFinite(page) && page > 0 ? page : 1;
}

/** The page's canonical path: the listing without sort or search, keeping only its page number. */
export function canonicalListingPath(pathname: string, search: string): string {
    const page = pageNumber(new URL(`http://x${pathname}${search}`));
    return page > 1 ? `${pathname}?page=${page}` : pathname;
}

/** The price and availability filters in a listing address (?min_price=500&max_price=2000&in_stock=1). */
export interface ListingFilters {
    /** Rupees as typed, or null when not filtering. */
    minPrice: string | null;
    maxPrice: string | null;
    inStock: boolean;
    /** Values picked for the store's product fields, by field key (spec[key][]=value in the address). */
    specs: Record<string, string[]>;
    /** "4 stars and up". */
    topRated: boolean;
}

/** A product field to filter by, with how many products have each of its values. */
export interface FieldFacet {
    key: string;
    label: string;
    values: { value: string; count: number }[];
}

/** The address parameter a field's picked values repeat in, one each, as a value can have a comma. */
export const specParam = (key: string) => `spec[${key}][]`;
const SPEC_PARAM = /^spec\[([^\]]+)\]\[\]$/;

/** A field's picked values (keys come from the address, so only its own are read). */
export const pickedValues = (specs: ListingFilters['specs'], key: string): string[] => (Object.prototype.hasOwnProperty.call(specs, key) ? specs[key] : []);
export const pickedCount = (specs: ListingFilters['specs']): number => Object.values(specs).flat().length;

/** The picks with this value added, or without it if it was there. */
export function togglePick(picked: string[], value: string): string[] {
    const others = picked.filter((each) => each.toLowerCase() !== value.toLowerCase());
    return others.length === picked.length ? [...picked, value] : others;
}

/** A listing's parameters with these changed (null or empty removes one), back on the first page. */
export function changedQuery(search: string, changes: Record<string, string | string[] | null>): URLSearchParams {
    const params = new URLSearchParams(search);
    params.delete('page');
    Object.entries(changes).forEach(([key, value]) => {
        params.delete(key);
        [value ?? []].flat().filter(Boolean).forEach((each) => params.append(key, each));
    });
    return params;
}

/** A price as the filters accept it: rupees, with at most two decimals. */
export const PRICE_FILTER_FORMAT = /^\d+(\.\d{1,2})?$/;

export function listingFilters(params: URLSearchParams): ListingFilters {
    const price = (key: string) => {
        const value = params.get(key)?.trim() ?? '';
        return PRICE_FILTER_FORMAT.test(value) ? value : null;
    };
    const specs = new Map<string, string[]>();
    params.forEach((value, name) => {
        const key = SPEC_PARAM.exec(name)?.[1];
        if (key && value.trim()) specs.set(key, [...(specs.get(key) ?? []), value.trim()]);
    });
    return {
        minPrice: price('min_price'),
        maxPrice: price('max_price'),
        inStock: params.get('in_stock') === '1',
        specs: Object.fromEntries(specs),
        topRated: params.get('min_rating') === '4',
    };
}

export function hasListingFilters({ minPrice, maxPrice, inStock, specs, topRated }: ListingFilters): boolean {
    return minPrice !== null || maxPrice !== null || inStock || pickedCount(specs) > 0 || topRated;
}
