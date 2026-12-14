import type { ImageLike } from '../utils/images';
import type { Money } from '../lib/money';

export interface ProductAttribute {
    id?: number | string;
    key: string;
    value: string;
    /** Set when the row holds the value of one of the store's fields. */
    product_field_id?: number | null;
    /** A number field's unit, sent for the product page. */
    unit?: string | null;
    _destroy?: boolean;
}

export interface ProductVariant {
    id?: number | string;
    name: string;
    sku: string;
    /** Rupees as an exact decimal string from the API (a number while being edited). */
    price: Money;
    /** The printed MRP (inclusive of all taxes), shown struck through; null when the store didn't set one. */
    mrp?: Money | null;
    stock: number;
    /** False for a size the store has switched off; absent in older data. */
    is_active?: boolean;
    _destroy?: boolean;
}

export interface Product {
    id: number | string;
    name: string;
    price: Money;
    slug: string;
    description?: string;
    status: 'active' | 'inactive' | 'archived' | 'draft';
    org_id?: number | string;
    category_id: number | string;
    category?: {
        id: number | string;
        name: string;
        slug?: string;
    };
    reviews_count?: number;
    average_rating?: number | string;
    /** A fraction ("0.18"); null where the store's default rate applies. */
    gst_rate?: string | number | null;
    hsn_code?: string | null;
    variants: ProductVariant[];
    /** What the variants are chosen by, e.g. ["Colour", "Size"]; each is then named "Black / M". */
    option_names?: string[];
    product_attributes: ProductAttribute[];
    /** Responsive images from the API (see utils/images); a plain URL in older data. */
    images?: ImageLike[];
    image_url?: string;
}
