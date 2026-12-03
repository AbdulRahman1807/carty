import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import CategoryAPI, { Category, CategoryPayload } from "../api/category";

/* =========================
   Query Keys
========================= */

const CATEGORY_KEYS = {
  list: (page: number, perPage: number) =>
    ["categories", page, perPage] as const,
  all: ["categories", "all"] as const,
  detail: (id: number) => ["categories", id] as const,
};
 
/* =========================
   Queries
========================= */

export function useCategories(page = 1, perPage = 10) {
  return useQuery<{
    data: Category[];
    meta: {
      current_page: number;
      per_page: number;
      total_pages: number;
      total_count: number;
    };
  }>({
    queryKey: CATEGORY_KEYS.list(page, perPage),
    queryFn: async () => {
      const res = await CategoryAPI.list({
        page,
        per_page: perPage,
      });

      if (!res.success) {
        throw new Error(res.message || "Failed to fetch categories");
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
    }
  });
}

/** Every category in the store, in their arranged order (the API sends at most 100 a page). */
export function useAllCategories() {
  return useQuery<Category[]>({
    queryKey: CATEGORY_KEYS.all,
    queryFn: async () => {
      const all: Category[] = [];
      for (let page = 1; ; page++) {
        const res = await CategoryAPI.list({ page, per_page: 100 });
        if (!res.success) throw new Error(res.message || "Failed to fetch categories");
        all.push(...(res.data?.data ?? []));
        if (page >= (res.data?.meta?.total_pages ?? 1)) return all;
      }
    },
  });
}

/* =========================
   Mutations
========================= */

/**
 * Saves a new order for one parent's categories. The list shows it at once; if the server
 * refuses, the old order comes back (the caller shows why).
 */
export function useReorderCategories() {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: ({ parentId, ids }: { parentId: number | null; ids: number[] }) =>
      CategoryAPI.reorder(parentId, ids),
    onMutate: async ({ ids }) => {
      await qc.cancelQueries({ queryKey: CATEGORY_KEYS.all });
      const previous = qc.getQueryData<Category[]>(CATEGORY_KEYS.all);
      const positions = new Map(ids.map((id, index) => [id, index]));
      qc.setQueryData<Category[]>(CATEGORY_KEYS.all, (list) =>
        list?.map((c) => (positions.has(c.id) ? { ...c, position: positions.get(c.id)! } : c))
      );
      return { previous };
    },
    onError: (_err, _vars, context) => {
      if (context?.previous) qc.setQueryData(CATEGORY_KEYS.all, context.previous);
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: ["categories"] });
    },
  });
}

export function useCreateCategory() {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: (payload: CategoryPayload) =>
      CategoryAPI.create(payload),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["categories"] });
    },
  });
}

export function useUpdateCategory() {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: ({
      id,
      payload,
    }: {
      id: number;
      payload: Partial<CategoryPayload>;
    }) => CategoryAPI.update(id, payload),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["categories"] });
    },
  });
}

export function useDeleteCategory() {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: (id: number) => CategoryAPI.delete(id),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["categories"] });
    },
  });
}