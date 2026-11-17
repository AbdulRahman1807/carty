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
