import { apiClient } from './apiService';
import type { Product } from '../types/product';
import type { ResponsiveImageData } from '../utils/images';
import type { Category } from './category';
import { toRailsFormData } from '../utils/railsFormData';

// ─────────────────────────── shared types

export type ScheduleStatus = 'live' | 'scheduled' | 'ended' | 'off';

export interface Announcement {
    id: number;
    message: string;
    link_label: string | null;
    link_url: string | null;
}

export interface AdminAnnouncement extends Announcement {
    starts_at: string | null;
    ends_at: string | null;
    is_active: boolean;
    status: ScheduleStatus;
}

export interface Banner {
    id: number;
    title: string;
    subtitle: string | null;
    button_label: string | null;
    link_url: string | null;
    image: ResponsiveImageData | null;
    mobile_image: ResponsiveImageData | null;
}

export interface AdminBanner extends Banner {
    position: number;
    starts_at: string | null;
    ends_at: string | null;
    is_active: boolean;
    status: ScheduleStatus;
}

export type CollectionKind = 'manual' | 'automatic';
export type CollectionSortOrder = 'manual' | 'newest' | 'best_selling' | 'price_asc' | 'price_desc' | 'name_asc';

export interface CollectionRules {
    category_ids?: number[];
    min_price?: string;
    max_price?: string;
    attribute_key?: string;
    attribute_value?: string;
    added_within_days?: number;
    in_stock_only?: boolean;
}

export interface Collection {
    id: number;
    name: string;
    slug: string;
    description: string | null;
    image: ResponsiveImageData | null;
}

export interface AdminCollection extends Collection {
    kind: CollectionKind;
    rules: CollectionRules;
    sort_order: CollectionSortOrder;
    is_active: boolean;
    product_count: number;
    products?: Product[];
}

export type HomepageSectionKind = 'collection' | 'new_arrivals' | 'categories' | 'features' | 'promo';

export interface FeatureItem {
    icon: string;
    title: string;
    text?: string;
}

export interface HomepageSectionSettings {
    collection_id?: number;
    limit?: number;
    button_label?: string;
    link_url?: string;
    items?: FeatureItem[];
}

export interface AdminHomepageSection {
    id: number | null;
    kind: HomepageSectionKind;
    title: string | null;
    subtitle: string | null;
    settings: HomepageSectionSettings;
    position: number;
    is_active: boolean;
}

export interface AdminHomepage {
    sections: AdminHomepageSection[];
    is_default: boolean;
    kinds: Record<HomepageSectionKind, string>;
    feature_icons: string[];
    product_limits: { min: number; max: number };
    collections: { id: number; name: string; is_active: boolean }[];
}

/** A homepage section as shoppers get it, with its products or categories filled in. */
export interface HomeSection {
    id: number | null;
    kind: HomepageSectionKind;
    title: string | null;
    subtitle: string | null;
    products?: Product[];
    collection?: { name: string; slug: string };
    categories?: Category[];
    items?: FeatureItem[];
    button_label?: string | null;
    link_url?: string | null;
}

export interface StorefrontHome {
    banners: Banner[];
    sections: HomeSection[];
}

export interface Page<T> {
    data: T[];
    meta: { current_page: number; per_page: number; total_pages: number; total_count: number };
}

type Envelope<T> = { success: boolean; message?: string; data: T };

// ─────────────────────────── storefront (public)

export const storefrontContentApi = {
    async getHome(): Promise<StorefrontHome> {
        const response = await apiClient.get<Envelope<StorefrontHome>>('/storefront/home');
        return response.data.data;
    },

    async listCollections(): Promise<Collection[]> {
        const response = await apiClient.get<Envelope<{ data: Collection[] }>>('/collections');
        return response.data.data.data;
    },

    async getCollection(slug: string, page = 1, perPage = 24): Promise<Page<Product> & { collection: Collection }> {
        const response = await apiClient.get<Envelope<Page<Product> & { collection: Collection }>>(
            `/collections/${encodeURIComponent(slug)}`,
            { params: { page, per_page: perPage } }
        );
        return response.data.data;
    },
};

// ─────────────────────────── admin (owners and staff)

export interface CollectionInput {
    name: string;
    description?: string;
    kind: CollectionKind;
    sort_order: CollectionSortOrder;
    is_active: boolean;
    rules?: CollectionRules;
    product_ids?: number[];
    image?: File;
    remove_image?: boolean;
}

export interface BannerInput {
    title: string;
    subtitle?: string;
    button_label?: string;
    link_url?: string;
    starts_at?: string | null;
    ends_at?: string | null;
    is_active: boolean;
    image?: File;
    mobile_image?: File;
    remove_mobile_image?: boolean;
}

export interface AnnouncementInput {
    message: string;
    link_label?: string;
    link_url?: string;
    starts_at?: string | null;
    ends_at?: string | null;
    is_active: boolean;
}

export const adminContentApi = {
    // Collections
    async listCollections(): Promise<{ data: AdminCollection[]; sort_orders: Record<CollectionSortOrder, string> }> {
        const response = await apiClient.get<Envelope<{ data: AdminCollection[]; sort_orders: Record<CollectionSortOrder, string> }>>('/admin/collections');
        return response.data.data;
    },
    async getCollection(id: number): Promise<AdminCollection> {
        const response = await apiClient.get<Envelope<AdminCollection>>(`/admin/collections/${id}`);
        return response.data.data;
    },
    async saveCollection(id: number | null, input: CollectionInput): Promise<AdminCollection> {
        // A manual collection with no products still has to say so: send an explicit empty list.
        const body = toRailsFormData('collection', { ...input, product_ids: undefined });
        if (input.product_ids) {
            if (input.product_ids.length === 0) body.append('collection[product_ids][]', '');
            input.product_ids.forEach((productId) => body.append('collection[product_ids][]', String(productId)));
        }
        const response = id
            ? await apiClient.patch<Envelope<AdminCollection>>(`/admin/collections/${id}`, body)
            : await apiClient.post<Envelope<AdminCollection>>('/admin/collections', body);
        return response.data.data;
    },
    async deleteCollection(id: number): Promise<void> {
        await apiClient.delete(`/admin/collections/${id}`);
    },
    async previewCollection(rules: CollectionRules, sortOrder: CollectionSortOrder): Promise<{ count: number; products: Product[] }> {
        const response = await apiClient.post<Envelope<{ count: number; products: Product[] }>>('/admin/collections/preview', {
            collection: { rules, sort_order: sortOrder },
        });
        return response.data.data;
    },

    // Banners
    async listBanners(): Promise<AdminBanner[]> {
        const response = await apiClient.get<Envelope<{ data: AdminBanner[] }>>('/admin/banners');
        return response.data.data.data;
    },
    async saveBanner(id: number | null, input: BannerInput): Promise<AdminBanner> {
        const body = toRailsFormData('banner', { ...input });
        const response = id
            ? await apiClient.patch<Envelope<AdminBanner>>(`/admin/banners/${id}`, body)
            : await apiClient.post<Envelope<AdminBanner>>('/admin/banners', body);
        return response.data.data;
    },
    async deleteBanner(id: number): Promise<void> {
        await apiClient.delete(`/admin/banners/${id}`);
    },
    async reorderBanners(ids: number[]): Promise<AdminBanner[]> {
        const response = await apiClient.put<Envelope<{ data: AdminBanner[] }>>('/admin/banners/reorder', { ids });
        return response.data.data.data;
    },

    // Announcements
    async listAnnouncements(): Promise<{ data: AdminAnnouncement[]; current_id: number | null }> {
        const response = await apiClient.get<Envelope<{ data: AdminAnnouncement[]; current_id: number | null }>>('/admin/announcements');
        return response.data.data;
    },
    async saveAnnouncement(id: number | null, input: AnnouncementInput): Promise<AdminAnnouncement> {
        const body = { announcement: input };
        const response = id
            ? await apiClient.patch<Envelope<AdminAnnouncement>>(`/admin/announcements/${id}`, body)
            : await apiClient.post<Envelope<AdminAnnouncement>>('/admin/announcements', body);
        return response.data.data;
    },
    async deleteAnnouncement(id: number): Promise<void> {
        await apiClient.delete(`/admin/announcements/${id}`);
    },

    // Homepage
    async getHomepage(): Promise<AdminHomepage> {
        const response = await apiClient.get<Envelope<AdminHomepage>>('/admin/homepage');
        return response.data.data;
    },
    async saveHomepage(sections: Omit<AdminHomepageSection, 'id' | 'position'>[]): Promise<AdminHomepage> {
        const response = await apiClient.put<Envelope<AdminHomepage>>('/admin/homepage', { sections });
        return response.data.data;
    },
};
