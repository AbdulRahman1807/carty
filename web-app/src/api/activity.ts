import { apiClient } from './apiService';

export type ActivityCategory = 'settings' | 'store' | 'team' | 'money' | 'content';

export interface ActivityChange {
    from: unknown;
    to: unknown;
}

export interface ActivityEvent {
    id: number;
    action: string;
    description: string;
    actor: { id: number | null; name: string | null; email: string | null; role: string | null };
    subject: { type: string; id: number; label: string | null } | null;
    changes: Record<string, ActivityChange>;
    metadata: Record<string, unknown>;
    ip_address: string | null;
    created_at: string;
}

export interface ActivityPage {
    data: ActivityEvent[];
    meta: { current_page: number; per_page: number; total_pages: number; total_count: number };
}

/** The store's activity log (owners only), newest first. */
export const activityApi = {
    async list(params: { page?: number; per_page?: number; category?: ActivityCategory }): Promise<ActivityPage> {
        const response = await apiClient.get<{ success: boolean; data: ActivityPage }>('/admin/activity_events', { params });
        return response.data.data;
    },
};
