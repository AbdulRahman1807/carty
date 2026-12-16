import type { OrderReturn, ReturnOptions } from './returns';
import type { ImageLike } from '../utils/images';
import { apiService } from "./apiService";
import type { Money } from '../lib/money';

// Amounts are rupees as exact decimal strings ("1899.5"), as Rails serialises decimal columns;
// read them with lib/money (toPaise / formatMoney), never with arithmetic on the raw value.

export interface OrderItem {
    id: number;
    product_id: number;
    product_variant_id?: number;
    product_name: string;
    variant_name?: string;
    product_description?: string;
    price: Money;
    quantity: number;
    total: Money;
    /** The product as it is now (for its picture and link). */
    product?: { id: number; name?: string; slug?: string; images?: ImageLike[] };
}

export interface RefundOperation {
    id: number;
    payment_id: number;
    order_id?: number;
    order_number?: string;
    amount: Money;
    currency: string;
    status: "requested" | "submitted" | "rate_limited" | "reconciliation_needed" | "processed" | "failed";
    gateway_refund_id?: string;
    reason?: string;
    idempotency_key?: string;
    financial_discrepancy: boolean;
    discrepancy_amount: Money;
    requires_manual_review: boolean;
    manual_review_reason?: string;
    last_gateway_status?: string;
    last_gateway_observed_at?: string;
    reconciliation_attempts_count: number;
    next_reconciliation_at?: string;
    created_at: string;
    updated_at: string;
    /** "razorpay", or how the store refunded a cash-on-delivery payment itself. */
    refund_method?: "razorpay" | "upi" | "bank_transfer" | "cash";
    /** The UPI / bank transfer reference the store recorded with a refund it paid itself. */
    external_reference?: string | null;
}

/** How the store refunded a customer who paid in cash on delivery. */
export type ManualRefundMethod = "upi" | "bank_transfer" | "cash";

export const MANUAL_REFUND_METHODS: { value: ManualRefundMethod; label: string }[] = [
    { value: "upi", label: "UPI" },
    { value: "bank_transfer", label: "Bank transfer" },
    { value: "cash", label: "Cash" },
];

/** A courier the team can pick when shipping (GET /admin/couriers). */
export interface Courier {
    code: string;
    name: string;
    /** True when the tracking link goes straight to this shipment; otherwise to the courier's tracking page. */
    links_to_shipment: boolean;
}

export interface Payment {
    id: number;
    order_id: number;
    amount: Money;
    currency: string;
    status: string;
    provider: string;
    gateway_payment_id?: string;
    payment_reference?: string;
    gateway_order_id?: string;
    total_refunded_amount: Money;
    financial_discrepancy: boolean;
    requires_manual_review: boolean;
    /** Set when this payment paid an order that was already paid: it is to be refunded. */
    duplicate_of_payment_id?: number | null;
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
    amount: Money;
    taxable_value: Money;
    tax_amount: Money;
    cgst: Money;
    sgst: Money;
    igst: Money;
    reason?: string | null;
}

/** What the store team sends to change an order's status (PATCH /orders/:id). */
export interface StatusChange {
    status: string;
    carrier_name?: string;
    tracking_number?: string;
    tracking_url?: string;
    /** Shown on the order's timeline; for a cancellation, the reason. */
    notes?: string;
}

export interface Order {
    id: number;
    order_number: string;
    status: "pending" | "confirmed" | "processing" | "shipped" | "delivered" | "cancelled" | "payment_requires_review"
        | "return_requested" | "return_approved" | "return_rejected" | "returned";
    payment_status: "unpaid" | "paid" | "refunded" | "partially_refunded";
    payment_method?: "online" | "cash_on_delivery";
    /** What the courier collects at the door (zero unless an unpaid cash-on-delivery order). */
    amount_due_on_delivery?: Money;
    /** Admin view: the courier brought it back undelivered can be recorded (a shipped order). */
    can_return_to_origin?: boolean;
    subtotal: Money;
    discount?: Money;
    coupon_code?: string;
    tax: Money;
    shipping_fee: Money;
    total: Money;
    /** The pricing snapshot taken at checkout (read with utils/tax). */
    pricing_details?: unknown;
    carrier_name?: string | null;
    tracking_number?: string | null;
    tracking_url?: string | null;
    /** Admin view: the statuses the store team can move this order to (the order lifecycle). */
    next_statuses?: string[];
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
    /** Paid at checkout, not yet confirmed by the bank: it mustn't be paid again. */
    payment_awaiting_capture?: boolean;
    user: {
        id: number;
        name: string;
        email_address: string;
    };
    order_items: OrderItem[];
    payments?: Payment[];
    refund_operations?: RefundOperation[];
    /** Customer view: whether (and what) they can still return. */
    return_options?: ReturnOptions;
    /** Return requests (the store team's view includes internal notes). */
    order_returns?: OrderReturn[];
}

/** One line of the store team's order list (GET /orders); the whole order comes from get(id). */
export type OrderSummary = Pick<Order, "id" | "order_number" | "status" | "payment_status" | "payment_method" | "total"
    | "created_at" | "shipping_address" | "user">;

const BASE_PATH = "/orders";

const OrderAPI = {
    /**
     * GET /api/v1/orders?page=&per_page= (the store team's list)
     */
    list(params?: { page?: number; per_page?: number }) {
        return apiService.get<{
            data: OrderSummary[];
            meta: {
                current_page: number;
                per_page: number;
                total_pages: number;
                total_count: number;
                total_revenue?: Money;
                pending_count?: number;
                completed_count?: number;
            };
        }>(BASE_PATH, params);
    },

    get(id: number) {
        return apiService.get<Order>(`${BASE_PATH}/${id}`);
    },

    /** A status change from the order screen; shipping needs the carrier and tracking number. */
    update(id: number, payload: StatusChange) {
        return apiService.patch<Order>(`${BASE_PATH}/${id}`, { order: payload });
    },

    /** The courier couldn't deliver and brought the parcel back: cancels the order. */
    returnToOrigin(id: number, payload: { reason?: string; restock: boolean }) {
        return apiService.patch<Order>(`${BASE_PATH}/${id}/return_to_origin`, payload);
    },

    /** The couriers offered when marking an order shipped. */
    couriers() {
        return apiService.get<Courier[]>("/admin/couriers");
    },
};

export default OrderAPI;
