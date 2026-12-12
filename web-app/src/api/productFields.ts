import { apiClient } from './apiService';

export type ProductFieldKind = 'text' | 'pick_list' | 'number';

export interface ProductField {
    id: number;
    key: string;
    label: string;
    kind: ProductFieldKind;
    choices: string[];
    unit: string | null;
    filterable: boolean;
    all_products: boolean;
    position: number;
}

/** A field as Settings lists it. */
export interface AdminProductField extends ProductField {
    category_ids: number[];
    /** How many products have a value for it. */
    products_count: number;
}

export type ProductFieldInput = Pick<ProductField, 'label' | 'kind' | 'choices' | 'filterable' | 'all_products'> & {
    unit: string;
    category_ids: number[];
};

/** One category's fields: its own, in its order, and those it gets from elsewhere. */
export interface CategoryFields {
    assigned: ProductField[];
    inherited: ProductField[];
}

type Envelope<T> = { data: T };

export const productFieldsApi = {
    async list(): Promise<AdminProductField[]> {
        const response = await apiClient.get<Envelope<AdminProductField[]>>('/admin/product_fields');
        return response.data.data;
    },
    async create(field: ProductFieldInput): Promise<void> {
        await apiClient.post('/admin/product_fields', { product_field: field });
    },
    async update(id: number, field: ProductFieldInput): Promise<void> {
        await apiClient.patch(`/admin/product_fields/${id}`, { product_field: field });
    },
    async remove(id: number): Promise<void> {
        await apiClient.delete(`/admin/product_fields/${id}`);
    },
    async reorder(ids: number[]): Promise<void> {
        await apiClient.put('/admin/product_fields/reorder', { ids });
    },
    async forCategory(categoryId: number): Promise<CategoryFields> {
        const response = await apiClient.get<Envelope<CategoryFields>>(`/admin/categories/${categoryId}/product_fields`);
        return response.data.data;
    },
    async orderForCategory(categoryId: number, ids: number[]): Promise<CategoryFields> {
        const response = await apiClient.put<Envelope<CategoryFields>>(`/admin/categories/${categoryId}/product_fields`, { ids });
        return response.data.data;
    },
};
