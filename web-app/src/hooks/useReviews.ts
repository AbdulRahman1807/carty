import { useQuery } from '@tanstack/react-query';
import { reviewsApi } from '../api/reviews';

/** Query key prefix for the team's review lists and count; invalidate it after moderating. */
export const ADMIN_REVIEWS_KEY = ['admin-reviews'] as const;

/** How many reviews wait for the team, for the sidebar (checked again every few minutes). */
export function usePendingReviewCount() {
    return useQuery({
        queryKey: [...ADMIN_REVIEWS_KEY, 'pending-count'],
        queryFn: async () => (await reviewsApi.adminList('pending', 1, 1)).meta.status_counts.pending,
        staleTime: 60_000,
        refetchInterval: 5 * 60_000,
    });
}
