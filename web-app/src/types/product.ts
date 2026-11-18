import type { ImageLike } from '../utils/images';
import type { Money } from '../lib/money';

export interface ProductAttribute {
    id?: number | string;
    key: string;
    value: string;
    _destroy?: boolean;
}

export interface ProductVariant {
    id?: number | string;
    name: string;
    sku: string;
    /** Rupees as an exact decimal string from the API (a number while being edited). */
    price: Money;
    stock: number;
    _destroy?: boolean;
}

export interface Product {
    id: number | string;
    name: string;
    price: Money;
    slug: string;
    description?: string;
    status: 'active' | 'inactive' | 'archived';
    org_id?: number | string;
    category_id: number | string;
    category?: {
        id: number | string;
        name: string;
        slug?: string;
    };
    reviews_count?: number;
    average_rating?: number | string;
    variants: ProductVariant[];
    product_attributes: ProductAttribute[];
    /** Responsive images from the API (see utils/images); a plain URL in older data. */
    images?: ImageLike[];
    image_url?: string;
}

export interface ProductFormData extends Omit<Product, 'id' | 'variants' | 'product_attributes' | 'category'> {
    id?: number | string;
    variants_attributes?: ProductVariant[];
    product_attributes_attributes?: ProductAttribute[];
    remove_image?: boolean;
}
