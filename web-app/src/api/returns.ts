import type { Money } from '../lib/money';
import { apiService } from './apiService';

/** A return request, as the customer and the store team see it. */
export interface OrderReturn {
    id: number;
    order_id: number;
    status: 'requested' | 'approved' | 'rejected' | 'completed';
    reason: string;
    /** What the customer wrote with the request. */
    customer_note?: string | null;
    refund_amount: Money;
    requested_at: string;
    actioned_at?: string | null;
    received_at?: string | null;
    return_items: {
        id: number;
        order_item_id: number;
        product_name: string;
        quantity: number;
        price: Money;
        reason?: string | null;
    }[];
    /** Store team only. */
    admin_notes?: string | null;
    customer?: { id: number; name: string; email: string } | null;
}

/** What a delivered order can still send back (computed by the API). */
export interface ReturnOptions {
    eligible: boolean;
    /** The last moment to request a return; null before delivery. */
    deadline: string | null;
    items: { order_item_id: number; returnable_quantity: number }[];
}

/** The reasons shoppers choose from (kept short; details go in the note). */
export const RETURN_REASONS = [
    'Damaged or defective',
    'Wrong item received',
    'Doesn’t fit',
    'Not as described',
    'Changed my mind',
    'Other',
] as const;

export const RETURN_STATUS_LABELS: Record<OrderReturn['status'], string> = {
    requested: 'Return requested',
    approved: 'Return approved',
    rejected: 'Return declined',
    completed: 'Returned and refunded',
};

export interface ReturnRequestPayload {
    reason: string;
    notes?: string;
    items: { order_item_id: number; quantity: number }[];
}

export const ReturnsAPI = {
    /** Customer: POST /orders/:id/return_request. A guest sends their order's guest token. */
    request(orderId: number, payload: ReturnRequestPayload, guestToken?: string) {
        const headers = guestToken ? { 'X-Guest-Order-Token': guestToken } : undefined;
        return apiService.post<OrderReturn>(`/orders/${orderId}/return_request`, payload, { headers });
    },

    /** Store team: approve; the customer is emailed the return address. */
    approve(returnId: number, notes?: string) {
        return apiService.patch<OrderReturn>(`/order_returns/${returnId}/approve`, { notes });
    },

    /** Store team: decline, with the reason the customer is told. */
    reject(returnId: number, reason: string) {
        return apiService.patch<OrderReturn>(`/order_returns/${returnId}/reject`, { reason });
    },

    /** Store team: the items are back; restock them and refund. */
    receive(returnId: number, payload: {
        restock: boolean;
        refund_amount?: string;
        notes?: string;
        /** For an order paid in cash on delivery: how the team refunded the customer, and the reference. */
        refund_method?: string;
        refund_reference?: string;
    }) {
        return apiService.patch<OrderReturn>(`/order_returns/${returnId}/receive`, payload);
    },
};
