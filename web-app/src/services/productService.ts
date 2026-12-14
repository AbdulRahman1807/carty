import { apiService } from '../api/apiService';
import type { Product } from '../types/product';
import type { Money } from '../lib/money';

/** A page of products (GET /products). */
export interface ProductPage {
  data: Product[];
  meta: { current_page: number; per_page: number; total_pages: number; total_count: number };
}

/**
 * What the product form sends: the product's own fields (name, status, category_id...), its
 * variants and specifications, and images to add (File), remove or reorder.
 */
export interface ProductPayload {
  [field: string]: unknown;
  id?: number | string;
  variants_attributes?: object[];
  /** Specifications: { id?, key, value, _destroy? } each. */
  product_attributes_attributes?: object[];
  variants?: object[];
  /** What the variants are chosen by, e.g. ["Colour", "Size"]; empty for none. */
  option_names?: string[];
  images?: unknown[];
  delete_image_ids?: number[];
  image_order_ids?: number[];
}

// Sent as multipart form fields (product[...]) so images can be uploaded with the product.
function buildProductFormData(data: ProductPayload) {
  const fd = new FormData();

  (data.variants_attributes ?? data.variants ?? []).forEach((variant, index) => {
    Object.entries(variant).forEach(([field, value]) => {
      if (value !== undefined && value !== null) {
        fd.append(`product[variants_attributes][${index}][${field}]`, String(value));
      }
    });
  });
  (data.product_attributes_attributes ?? []).forEach((attribute, index) => {
    Object.entries(attribute).forEach(([field, value]) => {
      if (value !== undefined && value !== null) {
        fd.append(`product[product_attributes_attributes][${index}][${field}]`, String(value));
      }
    });
  });
  // Always sent when given; one blank entry says "none", since an empty list can't be sent in a form.
  if (Array.isArray(data.option_names)) {
    const names = data.option_names as string[];
    (names.length ? names : ['']).forEach((name) => fd.append('product[option_names][]', name));
  }
  (data.images ?? []).forEach((image) => {
    if (image instanceof File) fd.append('product[images][]', image);
  });
  (data.delete_image_ids ?? []).forEach((id) => fd.append('product[delete_image_ids][]', String(id)));
  (data.image_order_ids ?? []).forEach((id) => fd.append('product[image_order_ids][]', String(id)));

  // The product's own fields (name, price, category_id...); lists and objects are handled above.
  Object.entries(data).forEach(([key, value]) => {
    if (value !== undefined && value !== null && typeof value !== 'object') {
      // A category of 0 is the form's "no category": sent empty, which clears it.
      fd.append(`product[${key}]`, key === 'category_id' && value === 0 ? '' : String(value));
    }
  });

  return fd;
}

/** One row of the navbar's search suggestions (GET /products/autocomplete). */
export interface ProductSuggestion {
  id: number;
  slug: string;
  name: string;
  category_name: string | null;
  min_price: Money | null;
  max_price: Money | null;
  image_url: string | null;
}

export const productService = {
  /** Live products matching what the shopper has typed so far (two letters at least). */
  autocomplete: (q: string, limit: number) =>
    apiService.get<ProductSuggestion[]>('/products/autocomplete', { q, limit }),

  /** Live products only, unless status asks for others ('all' for the admin product list). */
  getProducts: (params?: { page?: number; per_page?: number; search?: string; sort?: string; status?: 'all'; ids?: string }) =>
    apiService.get<ProductPage>('/products', params),

  getProduct: (id: string | number) =>
    apiService.get<Product>(`/products/${id}`),

  createProduct: async (data: ProductPayload) => {
    const formData = buildProductFormData(data);
    return apiService.post<Product>('/products', formData);
  },

  updateProduct: async (id: number, data: ProductPayload) => {
    const formData = buildProductFormData(data);
    return apiService.put<Product>(`/products/${id}`, formData);
  },

  deleteProduct: (id: string | number) =>
    apiService.delete(`/products/${id}`),
};