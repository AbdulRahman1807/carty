import type { FaqEntry } from '../api/storePages';

/** What the public /store_pages endpoint returns: only pages that have been written. */
export interface PublicStorePages {
    about: string | null;
    faq: FaqEntry[];
}
