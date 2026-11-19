/**
 * Razorpay Standard Checkout (checkout.js, loaded by loadRazorpayScript), as far as the app uses
 * it. https://razorpay.com/docs/payments/payment-gateway/web-integration/standard/
 */
export interface RazorpaySuccessResponse {
    razorpay_payment_id: string;
    razorpay_order_id: string;
    razorpay_signature: string;
}

export interface RazorpayCheckoutOptions {
    key: string;
    /** In paise. */
    amount: number;
    currency: string;
    name: string;
    description?: string;
    order_id: string;
    prefill?: { name?: string; email?: string; contact?: string };
    theme?: { color?: string };
    handler: (response: RazorpaySuccessResponse) => void;
    modal?: { ondismiss?: () => void };
}

export interface RazorpayCheckout {
    open(): void;
}

declare global {
    interface Window {
        Razorpay?: new (options: RazorpayCheckoutOptions) => RazorpayCheckout;
    }
}
