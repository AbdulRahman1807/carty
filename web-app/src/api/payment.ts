import { apiService } from "./apiService";

export interface CreatePaymentOrderResponse {
    razorpay_order_id: string;
    amount: number;
    currency: string;
    key_id: string;
    order_id: number;
    order_number: string;
    is_reused: boolean;
}

export interface VerifyPaymentPayload {
    order_id: number;
    razorpay_order_id: string;
    razorpay_payment_id: string;
    razorpay_signature: string;
    guest_token?: string;
}

export interface VerifyPaymentResponse {
    order_id: number;
    order_number: string;
    status: string;
    payment_status: string;
    requires_review: boolean;
    /** True when the gateway has not confirmed capture yet; the webhook will finalize the order. */
    processing?: boolean;
    /** True when this order was already paid by another payment; this one will be refunded. */
    duplicate_payment?: boolean;
}

export const loadRazorpayScript = (): Promise<boolean> => {
    return new Promise((resolve) => {
        if (typeof window === "undefined") return resolve(false);
        if (window.Razorpay) return resolve(true);

        const script = document.createElement("script");
        script.src = "https://checkout.razorpay.com/v1/checkout.js";
        script.async = true;
        script.onload = () => resolve(true);
        script.onerror = () => resolve(false);
        document.body.appendChild(script);
    });
};

const PaymentAPI = {
    /**
     * POST /api/v1/payments/create_order
     * Idempotently creates or reuses a Razorpay gateway order for a local order.
     */
    createOrder(orderId: number, guestToken?: string) {
        const headers: Record<string, string> = {};
        if (guestToken) {
            headers["X-Guest-Order-Token"] = guestToken;
        }
        return apiService.post<CreatePaymentOrderResponse>("/payments/create_order", {
            order_id: orderId,
            guest_token: guestToken,
        }, { headers });
    },

    /**
     * POST /api/v1/payments/verify
     * Verifies the checkout HMAC signature and reconciles payment state with the order.
     */
    verify(payload: VerifyPaymentPayload) {
        const headers: Record<string, string> = {};
        if (payload.guest_token) {
            headers["X-Guest-Order-Token"] = payload.guest_token;
        }
        return apiService.post<VerifyPaymentResponse>("/payments/verify", payload, { headers });
    },
};

export default PaymentAPI;
