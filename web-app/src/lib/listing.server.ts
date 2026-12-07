import type { Category } from '../api/category';
import type { Page } from '../api/content';
import type { Product } from '../types/product';
import { apiGet, apiGetOr } from './api.server';
import { LISTING_PAGE_SIZE, listingFilters, pageNumber, type BrandFacet } from './listing';

const EMPTY_PAGE: Page<Product> = { data: [], meta: { current_page: 1, per_page: LISTING_PAGE_SIZE, total_pages: 0, total_count: 0 } };

/** The store's active categories, for the filter list (empty while the store is closed). */
export async function activeCategories(request: Request): Promise<Category[]> {
    const result = await apiGetOr<{ data: Category[] }>(request, '/categories', { data: [] }, { per_page: 100 });
    return result.data.filter((category) => category.is_active);
}

/** One page of products for a listing URL: its search, sort, category, price and availability filters. */
export async function listingProducts(request: Request, categorySlugs: string[]): Promise<Page<Product>> {
    const url = new URL(request.url);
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
            brand: filters.brands.length ? filters.brands.join(',') : undefined,
            min_rating: filters.topRated ? '4' : undefined,
        });
    } catch {
        return EMPTY_PAGE;
    }
}

/** The brands to filter this listing by, counted among its other filters (none if it has no brands or the API is down). */
export async function listingBrands(request: Request, categorySlugs: string[]): Promise<BrandFacet[]> {
    const url = new URL(request.url);
    const filters = listingFilters(url.searchParams);
    const result = await apiGetOr<{ brands: BrandFacet[] }>(request, '/products/facets', { brands: [] }, {
        search: url.searchParams.get('search') ?? undefined,
        category_slugs: categorySlugs.length ? categorySlugs.join(',') : undefined,
        min_price: filters.minPrice ?? undefined,
        max_price: filters.maxPrice ?? undefined,
        in_stock: filters.inStock ? '1' : undefined,
        min_rating: filters.topRated ? '4' : undefined,
    });
    return result.brands;
}
