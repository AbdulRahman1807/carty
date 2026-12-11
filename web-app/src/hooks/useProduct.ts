import { useQuery, useMutation, useQueryClient, keepPreviousData } from '@tanstack/react-query';
import { productService } from '../services/productService';
import { Product } from '../types/product';
import type { ProductPayload } from '../services/productService';

export interface ProductsResponse {
  products: Product[];
  meta: {
    current_page: number;
    total_pages: number;
    total_count: number;
    per_page: number;
  };
}

/* ───────── GET PRODUCTS ───────── */

export function useProducts(page = 1, perPage = 10) {
  return useQuery<{
    data: Product[];
    meta: {
      current_page: number;
      per_page: number;
      total_pages: number;
      total_count: number;
      /** Over every product in the result, not just this page (store team only). */
      active_count?: number;
      low_stock_count?: number;
      out_of_stock_count?: number;
    };
  }>({
    queryKey: ['products', page, perPage],
    queryFn: async () => {
      // The admin list: every product, drafts and inactive ones included.
      const res = await productService.getProducts({
        page,
        per_page: perPage,
        status: 'all',
      });

      if (!res.success) {
        throw new Error(res.message || 'Failed to fetch products');
      }

      return {
        data: res.data?.data ?? [],
        meta: res.data?.meta ?? {
          current_page: page,
          per_page: perPage,
          total_pages: 1,
          total_count: 0,
        },
      };
    },
    placeholderData: keepPreviousData,
  });
}

/* ───────── GET SINGLE ───────── */

export const useProduct = (id: string | number) =>
  useQuery({
    queryKey: ['products', id],
    queryFn: async () => {
      const res = await productService.getProduct(id);
      if (!res.success) throw new Error(res.message);
      return res.data;
    },
    enabled: !!id,
  });

/* ───────── CREATE ───────── */

export const useCreateProduct = () => {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: async (data: ProductPayload) => {
      const res = await productService.createProduct(data);

      if (!res.success) {
        throw new Error(res.message || "Create failed");
      }

      return res;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['products'] });
    },
  });
};

/* ───────── UPDATE ───────── */

export const useUpdateProduct = () => {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: async ({ id, data }: { id: number; data: ProductPayload }) => {
      const res = await productService.updateProduct(id, data);

      if (!res.success) {
        throw new Error(res.message || "Update failed");
      }

      return res;
    },
    // Refetched after a refusal too: a stock conflict (409) means the list holds stale stock,
    // and reopening the form must start from the current figures.
    onSettled: (_, __, vars) => {
      qc.invalidateQueries({ queryKey: ['products'] });
      qc.invalidateQueries({ queryKey: ['products', vars.id] });
    },
  });
};

/* ───────── DELETE ───────── */

export const useDeleteProduct = () => {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: async (id: number) => {
      const res = await productService.deleteProduct(id);

      if (!res.success) {
        throw new Error(
          Array.isArray(res.error)
            ? res.error.join(", ")
            : res.message || "Delete failed"
        );
      }

      return res;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['products'] });
    },
  });
};