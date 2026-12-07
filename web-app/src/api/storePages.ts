import { apiClient } from './apiService';

export interface FaqEntry {
    question: string;
    answer: string;
}

/** The store's own About and FAQ pages; a page with nothing in it isn't published. */
export interface StorePages {
    about: string;
    faq: FaqEntry[];
}

export const storePagesApi = {
    async get(): Promise<StorePages> {
        const response = await apiClient.get<{ data: StorePages }>('/admin/store_pages');
        return response.data.data;
    },
    async save(pages: StorePages): Promise<StorePages> {
        const response = await apiClient.put<{ data: StorePages }>('/admin/store_pages', pages);
        return response.data.data;
    },
};
