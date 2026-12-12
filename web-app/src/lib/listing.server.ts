import type { Category } from '../api/category';
import type { Page } from '../api/content';
import type { Product } from '../types/product';
import { apiGet, apiGetOr } from './api.server';
import { LISTING_PAGE_SIZE, listingFilters, pageNumber, specParam, type FieldFacet, type ListingFilters } from './listing';

const EMPTY_PAGE: Page<Product> = { data: [], meta: { current_page: 1, per_page: LISTING_PAGE_SIZE, total_pages: 0, total_count: 0 } };

/** The field filters as the API reads them. */
const specQuery = ({ specs }: ListingFilters) => Object.fromEntries(Object.entries(specs).map(([key, values]) => [specParam(key), values]));

/** The store's active categories, for the filter list (empty while the store is closed). */
export async function activeCategories(request: Request): Promise<Category[]> {
    const result = await apiGetOr<{ data: Category[] }>(request, '/categories', { data: [] }, { per_page: 100 });
    return result.data.filter((category) => category.is_active);
}

/** One page of products for a listing URL: its search, sort, category, price and availability filters. */
export async function listingProducts(request: Request, url: URL, categorySlugs: string[]): Promise<Page<Product>> {
    const filters = listingFilters(url.searchParams);
    try {
        return await apiGet<Page<Product>>(request, '/products', {
            page: pageNumber(url),
            per_page: LISTING_PAGE_SIZE,
            search: url.searchParams.get('search') ?? undefined,
            sort: url.searchParams.get('sort') ?? undefined,
            category_slugs: categorySlugs.length ? categorySlugs.join(',') : undefined,
            min_price: filters.minPrice ?? undefined,
            max_price: filters.maxPrice ?? undefined,
            in_stock: filters.inStock ? '1' : undefined,
            ...specQuery(filters),
            min_rating: filters.topRated ? '4' : undefined,
        });
    } catch {
        return EMPTY_PAGE;
    }
}

/**
 * The product fields to filter this listing by, each counted among its other filters (the API leaves
 * a field's own pick out of its counts). None while the store is closed.
 */
export async function listingFacets(request: Request, url: URL, categorySlugs: string[]): Promise<FieldFacet[]> {
    const filters = listingFilters(url.searchParams);
    const result = await apiGetOr<{ fields: FieldFacet[] }>(request, '/products/facets', { fields: [] }, {
        search: url.searchParams.get('search') ?? undefined,
        category_slugs: categorySlugs.length ? categorySlugs.join(',') : undefined,
        min_price: filters.minPrice ?? undefined,
        max_price: filters.maxPrice ?? undefined,
        in_stock: filters.inStock ? '1' : undefined,
        min_rating: filters.topRated ? '4' : undefined,
        ...specQuery(filters),
    });
    return result.fields;
}
