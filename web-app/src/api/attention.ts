import { apiService } from './apiService';

/** A payment the owner must act on: a duplicate to refund, or one flagged for review or with a refund mismatch. */
export interface PaymentReview {
    payment_id: number;
    order_id: number;
    order_number: string;
    amount: string;
    currency: string;
    status: string;
    duplicate_of_payment_id: number | null;
    requires_manual_review: boolean;
    financial_discrepancy: boolean;
    review_reason: string | null;
    refundable_amount: string;
    created_at: string;
}

/** Razorpay reported something the store's records can't place, e.g. a refund already recorded against another payment. */
export interface ReconciliationAnomaly {
    id: number;
    anomaly_type: string;
    reason: string | null;
    gateway_refund_id: string;
    orders: { id: number; order_number: string }[];
    created_at: string;
}

export type AnomalyResolution = 'fixed' | 'no_action_needed';

interface Page<T> {
    data: T[];
}

/** Admin › Needs attention (owner only): payments to review and reconciliation anomalies to resolve. */
export const adminAttentionApi = {
    async paymentReviews(): Promise<PaymentReview[]> {
        const res = await apiService.get<Page<PaymentReview>>('/admin/payment_reviews', { per_page: 100 });
        return res.data?.data ?? [];
    },
    async anomalies(): Promise<ReconciliationAnomaly[]> {
        const res = await apiService.get<Page<ReconciliationAnomaly>>('/admin/reconciliation_anomalies', { per_page: 100 });
        return res.data?.data ?? [];
    },
    async resolveAnomaly(id: number, resolution_action: AnomalyResolution, notes: string): Promise<void> {
        await apiService.post(`/admin/reconciliation_anomalies/${id}/resolve`, { resolution_action, notes });
    },
};
