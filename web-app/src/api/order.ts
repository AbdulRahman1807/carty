import type { OrderReturn } from './returns';
import { apiService } from "./apiService";

export interface OrderItem {
    id: number;
    product_id: number;
    product_variant_id?: number;
    product_name: string;
    variant_name?: string;
    product_description?: string;
    price: number;
    quantity: number;
    total: number;
    product?: any;
}

export interface RefundOperation {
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

export interface Payment {
    id: number;
    order_id: number;
    amount: number;
    currency: string;
    status: string;
    provider: string;
    gateway_payment_id?: string;
    payment_reference?: string;
    gateway_order_id?: string;
    total_refunded_amount: number;
    financial_discrepancy: boolean;
    requires_manual_review: boolean;
    last_refund_audited_at?: string;
    created_at: string;
    updated_at: string;
    refund_operations?: RefundOperation[];
}

export interface CreditNote {
    id: number;
    credit_note_number: string;
    issued_at: string;
    original_invoice_number: string;
    amount: number | string;
    taxable_value: number | string;
    tax_amount: number | string;
    cgst: number | string;
    sgst: number | string;
    igst: number | string;
    reason?: string | null;
}

export interface Order {
    id: number;
    order_number: string;
    status: "pending" | "confirmed" | "processing" | "shipped" | "delivered" | "cancelled" | "payment_requires_review"
        | "return_requested" | "return_approved" | "return_rejected" | "returned";
    payment_status: "unpaid" | "paid" | "refunded" | "partially_refunded";
    subtotal: number;
    discount?: number;
    coupon_code?: string;
    tax: number;
    shipping_fee: number;
    total: number;
    pricing_details?: any;
    invoice_number?: string | null;
    invoiced_at?: string | null;
    credit_notes?: CreditNote[];
    shipping_address?: {
        full_name?: string;
        email?: string;
        phone?: string;
        address?: string;
        city?: string;
        state?: string;
        zip_code?: string;
        country?: string;
    };
    created_at: string;
    expires_at?: string;
    is_expired?: boolean;
    user: {
        id: number;
        name: string;
        email_address: string;
    };
    order_items: OrderItem[];
    payments?: Payment[];
    refund_operations?: RefundOperation[];
    /** Return requests (the store team's view includes internal notes). */
    order_returns?: OrderReturn[];
}

const BASE_PATH = "/orders";

const OrderAPI = {
    /**
     * GET /api/v1/orders?page=&per_page=
     */
    list(params?: { page?: number; per_page?: number }) {
        return apiService.get<{
            data: Order[];
            meta: {
                current_page: number;
                per_page: number;
                total_pages: number;
                total_count: number;
                total_revenue?: number;
                pending_count?: number;
                completed_count?: number;
            };
        }>(BASE_PATH, params);
    },

    create(payload: any) {
        return apiService.post<Order>(BASE_PATH, payload);
    },

    get(id: number) {
        return apiService.get<Order>(`${BASE_PATH}/${id}`);
    },

    update(id: number, payload: { status?: string; payment_status?: string }) {
        return apiService.patch<Order>(`${BASE_PATH}/${id}`, { order: payload });
    },
};

export default OrderAPI;
