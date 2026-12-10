import { apiService } from "./apiService";

export interface AdminRefundOperation {
    id: number;
    payment_id: number;
    order_id?: number;
    order_number?: string;
    amount: number;
    currency: string;
    status: "requested" | "submitted" | "rate_limited" | "reconciliation_needed" | "processed" | "failed";
    gateway_refund_id?: string;
    reason?: string;
    idempotency_key?: string;
    financial_discrepancy: boolean;
    discrepancy_amount: number;
    requires_manual_review: boolean;
    manual_review_reason?: string;
    last_gateway_status?: string;
    last_gateway_observed_at?: string;
    reconciliation_attempts_count: number;
    next_reconciliation_at?: string;
    created_at: string;
    updated_at: string;
}

export interface AdminRefundListParams {
    page?: number;
    per_page?: number;
    status?: string;
    financial_discrepancy?: boolean;
    requires_manual_review?: boolean;
    order_number?: string;
    payment_id?: number;
}

export const AdminRefundAPI = {
    /**
     * GET /api/v1/admin/refunds
     */
    list(params?: AdminRefundListParams) {
        return apiService.get<{
            data: AdminRefundOperation[];
            meta: {
                current_page: number;
                per_page: number;
                total_pages: number;
                total_count: number;
            };
        }>("/admin/refunds", params);
    },

    /**
     * POST /api/v1/admin/refunds/:id/reconcile (Async HTTP 202 Accepted)
     */
    reconcile(refundId: number) {
        return apiService.post<AdminRefundOperation>(`/admin/refunds/${refundId}/reconcile`);
    },

    /**
     * POST /api/v1/admin/refunds/:id/mark_failed
     * For a refund Razorpay never confirmed: the server checks Razorpay has no record of it first.
     */
    markFailed(refundId: number) {
        return apiService.post<AdminRefundOperation>(`/admin/refunds/${refundId}/mark_failed`);
    },
};

export default AdminRefundAPI;

