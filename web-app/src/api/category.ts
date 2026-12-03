import { apiService } from "./apiService";
import type { ResponsiveImageData } from '../utils/images';

export interface Category {
  id: number;
  org_id: number;
  name: string;
  slug: string;
  parent_id?: number | null;
  is_active: boolean;
  /** Place among the categories with the same parent, from 0 (set by dragging, see reorder). */
  position: number;
  created_at: string;
  updated_at: string;
  /** Responsive versions of the category image; image_url is its default URL. */
  image?: ResponsiveImageData | null;
  image_url?: string | null;
  products_count?: number;
}

/** A category's editable fields (its slug is made by the server from the name). */
export interface CategoryPayload {
  name: string;
  parent_id?: number | null;
  is_active?: boolean;
  image?: File | null;
  remove_image?: boolean;
}

const BASE_PATH = "/categories";

const categoryToFormData = (payload: Partial<CategoryPayload>) => {
  const fd = new FormData();

  if (payload.name !== undefined) {
    fd.append("category[name]", payload.name);
  }


  if (payload.parent_id !== undefined && payload.parent_id !== null) {
    fd.append("category[parent_id]", String(payload.parent_id));
  }

  if (payload.is_active !== undefined) {
    fd.append("category[is_active]", String(payload.is_active));
  }

  if (payload.image) {
    fd.append("category[image]", payload.image);
  }

  if (payload.remove_image !== undefined) {
    fd.append("category[remove_image]", String(payload.remove_image));
  }

  return fd;
};

const CategoryAPI = {
  /**
   * GET /api/v1/categories?page=&per_page=
   */
  list(params?: { page?: number; per_page?: number }) {
    return apiService.get<{
      data: Category[];
      meta: {
        current_page: number;
        per_page: number;
        total_pages: number;
        total_count: number;
      };
    }>(BASE_PATH, params);
  },

  get(id: number) {
    return apiService.get<Category>(`${BASE_PATH}/${id}`);
  },

  create(payload: CategoryPayload) {
    return apiService.post<Category>(BASE_PATH, categoryToFormData(payload));
  },

  update(id: number, payload: Partial<CategoryPayload>) {
  return apiService.patch<Category>(
    `${BASE_PATH}/${id}`,
    categoryToFormData(payload)
  );
},

  delete(id: number) {
    return apiService.delete<void>(`${BASE_PATH}/${id}`);
  },

  /** PUT /api/v1/categories/reorder: every category under the parent (null: the top level), in their new order. */
  reorder(parentId: number | null, ids: number[]) {
    return apiService.put<{ data: Category[] }>(`${BASE_PATH}/reorder`, { parent_id: parentId, ids });
  },
};

export default CategoryAPI;