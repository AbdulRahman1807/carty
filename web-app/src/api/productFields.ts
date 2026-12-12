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
    /** Makes a pick list's choices out of whatever values it lacks. */
    add_values_as_choices?: boolean;
};

/** A name ordinary specifications use, with the field that already has it, if any. */
export interface SpecName {
    name: string;
    products_count: number;
    field_id: number | null;
}

/** What turning the specifications of a name into field values does. */
export interface LinkingResult {
    field: { label: string; kind: ProductFieldKind; choices: string[]; unit: string | null };
    linked_count: number;
    unlinked_count: number;
    unlinked: { product_id: number; product_name: string; value: string; reason: string }[];
}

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
    /** The fields a product in this category has, in the order shown; with none, those for all products. */
    async applicable(categoryId: number | null): Promise<ProductField[]> {
        const response = await apiClient.get<Envelope<ProductField[]>>('/admin/product_fields/applicable', {
            params: categoryId ? { category_id: categoryId } : {},
        });
        return response.data.data;
    },
    async otherSpecs(): Promise<SpecName[]> {
        const response = await apiClient.get<Envelope<SpecName[]>>('/admin/product_fields/other_specs');
        return response.data.data;
    },
    async fromSpec(name: string, field: Partial<ProductFieldInput>, preview: boolean): Promise<LinkingResult> {
        const response = await apiClient.post<Envelope<LinkingResult>>('/admin/product_fields/from_spec', { name, preview, product_field: field });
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
