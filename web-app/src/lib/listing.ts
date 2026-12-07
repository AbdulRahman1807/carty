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
    /** Brands picked, as typed in the address (comma-separated there). */
    brands: string[];
    /** "4 stars and up". */
    topRated: boolean;
}

/** A brand to filter by, with how many products carry it. */
export interface BrandFacet {
    value: string;
    count: number;
}

/** A price as the filters accept it: rupees, with at most two decimals. */
export const PRICE_FILTER_FORMAT = /^\d+(\.\d{1,2})?$/;

export function listingFilters(params: URLSearchParams): ListingFilters {
    const price = (key: string) => {
        const value = params.get(key)?.trim() ?? '';
        return PRICE_FILTER_FORMAT.test(value) ? value : null;
    };
    const brands = (params.get('brand') ?? '').split(',').map((brand) => brand.trim()).filter(Boolean);
    return {
        minPrice: price('min_price'),
        maxPrice: price('max_price'),
        inStock: params.get('in_stock') === '1',
        brands,
        topRated: params.get('min_rating') === '4',
    };
}

export function hasListingFilters({ minPrice, maxPrice, inStock, brands, topRated }: ListingFilters): boolean {
    return minPrice !== null || maxPrice !== null || inStock || brands.length > 0 || topRated;
}
