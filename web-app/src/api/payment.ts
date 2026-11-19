import { apiService, type ApiError } from "./apiService";

/** POST /payments/refund: the refund recorded or started for a payment. */
export interface RefundResult {
    payment_id: number;
    order_id: number;
    order_status: string;
    payment_status: string;
    refund_id?: string | null;
    idempotency_key: string;
    status: string;
    operation_status: string;
    is_reused: boolean;
}

/** The refund-intent fields that decide where an intent is stored. */
type RefundScope = Parameters<typeof getRefundStorageKey>[0];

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

export interface StoredRefundIntent {
    idempotency_key: string;
    scope: string;
    payment_id?: number;
    razorpay_order_id?: string;
    amount?: number;
    amount_paise?: number;
    reason?: string;
    status: "in_flight" | "pending_gateway" | "completed";
    gateway_refund_id?: string;
    user_id?: string | number;
    org_id?: string | number;
    created_at: number;
    updated_at: number;
}

export class RefundStorageUnavailableError extends Error {
    constructor(message = "Persistent browser storage is unavailable or restricted. Refund aborted to prevent duplicate gateway operations.") {
        super(message);
        this.name = "RefundStorageUnavailableError";
    }
}

function getRefundStorage(): Storage | null {
    if (typeof localStorage !== "undefined") {
        try {
            return localStorage;
        } catch {
            // Storage access blocked or restricted
        }
    }
    if (typeof sessionStorage !== "undefined") {
        try {
            return sessionStorage;
        } catch {
            // Storage access blocked or restricted
        }
    }
    return null;
}

export function getRefundStorageKey(payload: {
    payment_id?: number;
    razorpay_order_id?: string;
    user_id?: string | number;
    org_id?: string | number;
}): string {
    if (payload.payment_id !== undefined && payload.payment_id !== null) {
        return `carty_refund_intent_pay_${payload.payment_id}`;
    }
    if (payload.razorpay_order_id) {
        return `carty_refund_intent_rzp_${payload.razorpay_order_id}`;
    }
    throw new Error("Either payment_id or razorpay_order_id is required to initiate a refund.");
}

export function getStoredIntent(storageKey: string): StoredRefundIntent | null {
    const storage = getRefundStorage();
    if (!storage) return null;
    try {
        const raw = storage.getItem(storageKey);
        if (!raw) return null;
        const parsed: StoredRefundIntent = JSON.parse(raw);
        // Expiration check: intents older than 24 hours are expired
        if (Date.now() - (parsed.created_at || 0) > 24 * 60 * 60 * 1000) {
            storage.removeItem(storageKey);
            return null;
        }
        return parsed;
    } catch {
        return null;
    }
}

export function saveStoredIntent(storageKey: string, intent: StoredRefundIntent): void {
    const storage = getRefundStorage();
    if (!storage) {
        throw new RefundStorageUnavailableError(
            "Persistent browser storage (localStorage/sessionStorage) is unavailable or restricted. Cannot guarantee refresh-safe refund idempotency; refund aborted."
        );
    }
    try {
        storage.setItem(storageKey, JSON.stringify(intent));
    } catch (err: unknown) {
        const reason = err instanceof Error ? err.message : "Storage write error";
        throw new RefundStorageUnavailableError(
            `Failed to persist refund idempotency intent: ${reason}. Refund aborted to prevent duplicate gateway operations.`
        );
    }
}

export function removeStoredIntent(storageKey: string): void {
    const storage = getRefundStorage();
    if (!storage) return;
    try {
        storage.removeItem(storageKey);
    } catch {
        // Ignore storage errors
    }
}

export function clearRefundIntents(options?: {
    userId?: string | number;
    orgId?: string | number;
    all?: boolean;
}): number {
    const storage = getRefundStorage();
    if (!storage) return 0;
    let clearedCount = 0;
    try {
        const allKeys: string[] = [];
        if (typeof storage.length === "number" && typeof storage.key === "function") {
            for (let i = 0; i < storage.length; i++) {
                const k = storage.key(i);
                if (k) allKeys.push(k);
            }
        } else {
            allKeys.push(...Object.keys(storage));
        }

        const keysToRemove: string[] = [];
        for (const key of allKeys) {
            if (!key.startsWith("carty_refund_intent_")) continue;

            if (options?.all || (!options?.userId && !options?.orgId)) {
                keysToRemove.push(key);
                continue;
            }

            const item = storage.getItem(key);
            if (item) {
                try {
                    const parsed = JSON.parse(item);
                    if (options?.userId !== undefined && String(parsed.user_id) === String(options.userId)) {
                        keysToRemove.push(key);
                        continue;
                    }
                    if (options?.orgId !== undefined && String(parsed.org_id) === String(options.orgId)) {
                        keysToRemove.push(key);
                        continue;
                    }
                } catch {
                    // Not a JSON refund intent (another app's key): leave it alone.
                }
            }
        }

        for (const k of keysToRemove) {
            storage.removeItem(k);
            clearedCount++;
        }
    } catch {
        // Storage access error
    }
    return clearedCount;
}

if (typeof window !== "undefined" && typeof window.addEventListener === "function") {
    window.addEventListener("auth-logout", () => {
        clearRefundIntents({ all: true });
    });
}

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

    /**
     * POST /api/v1/payments/refund
     * Executes an authoritative, idempotent refund for an order's payment.
     * Manages a durable logical refund intent across browser retries, timeouts, and page reloads:
     * - Reuses the identical idempotency key across retries and refreshes.
     * - Preserves the key on HTTP 202 (pending gateway settlement); does NOT retire pending intents prematurely.
     * - Blocks attempts to alter the amount or payment parameters for an unresolved intent.
     * - Retires the intent key only upon definitive terminal success (HTTP 200 processed) or fatal validation rejection (400/422).
     * - Distinguishes between payment_id and razorpay_order_id to eliminate key collisions.
     * - Enables subsequent legitimate partial refunds against remaining balance once a previous intent completes.
     */
    async refund(payload: {
        payment_id?: number;
        razorpay_order_id?: string;
        amount?: number;
        amount_paise?: number;
        reason?: string;
        idempotency_key?: string;
        user_id?: string | number;
        org_id?: string | number;
    }) {
        const storageKey = getRefundStorageKey(payload);
        let existing = getStoredIntent(storageKey);

        let idempotencyKey = payload.idempotency_key;

        if (existing) {
            // Guard against cross-user / cross-organization intent hijacking
            if (
                (payload.user_id !== undefined && existing.user_id !== undefined && String(payload.user_id) !== String(existing.user_id)) ||
                (payload.org_id !== undefined && existing.org_id !== undefined && String(payload.org_id) !== String(existing.org_id))
            ) {
                throw new Error(
                    `Cannot access or resume refund intent belonging to a different user or organization account.`
                );
            }

            // Case 1: Active unresolved intent (in-flight or pending gateway settlement)
            if (existing.status === "pending_gateway" || existing.status === "in_flight") {
                // Guard against parameter alteration on retry
                if (
                    (payload.amount !== undefined && existing.amount !== undefined && payload.amount !== existing.amount) ||
                    (payload.amount_paise !== undefined && existing.amount_paise !== undefined && payload.amount_paise !== existing.amount_paise)
                ) {
                    throw new Error(
                        `Cannot alter refund amount for unresolved refund intent (${existing.idempotency_key}). An existing refund is ${
                            existing.status === "pending_gateway" ? "pending gateway settlement" : "currently in flight"
                        }. Wait for settlement or complete the active intent first.`
                    );
                }

                // Prevent silent overwrite with a mismatched explicit key
                if (idempotencyKey && idempotencyKey !== existing.idempotency_key) {
                    throw new Error(
                        `Cannot overwrite active refund intent '${existing.idempotency_key}' with new key '${idempotencyKey}'. Complete or resolve the active intent first.`
                    );
                }

                idempotencyKey = existing.idempotency_key;
            } else if (existing.status === "completed") {
                // Case 2: Previous intent definitively completed.
                // If caller provided no key, this is a fresh legitimate partial refund intent.
                if (!idempotencyKey) {
                    existing = null;
                }
            }
        }

        // Generate stable, conforming UUID key if needed (>= 10 chars, alphanumeric + dashes)
        if (!idempotencyKey) {
            const rawUuid = typeof crypto !== "undefined" && crypto.randomUUID
                ? crypto.randomUUID()
                : `rfnd_${Date.now()}_${Math.random().toString(36).substring(2, 12)}`;
            idempotencyKey = `rfnd_${rawUuid}`.substring(0, 64);

            const newIntent: StoredRefundIntent = {
                idempotency_key: idempotencyKey,
                scope: storageKey,
                payment_id: payload.payment_id,
                razorpay_order_id: payload.razorpay_order_id,
                amount: payload.amount,
                amount_paise: payload.amount_paise,
                reason: payload.reason,
                status: "in_flight",
                user_id: payload.user_id,
                org_id: payload.org_id,
                created_at: Date.now(),
                updated_at: Date.now(),
            };
            // FAILS CLOSED: if persistent storage is unavailable or write throws, this halts before network call
            saveStoredIntent(storageKey, newIntent);
        } else if (!existing) {
            // Explicit idempotency_key provided on new intent: persist in storage before dispatch
            const newIntent: StoredRefundIntent = {
                idempotency_key: idempotencyKey,
                scope: storageKey,
                payment_id: payload.payment_id,
                razorpay_order_id: payload.razorpay_order_id,
                amount: payload.amount,
                amount_paise: payload.amount_paise,
                reason: payload.reason,
                status: "in_flight",
                user_id: payload.user_id,
                org_id: payload.org_id,
                created_at: Date.now(),
                updated_at: Date.now(),
            };
            saveStoredIntent(storageKey, newIntent);
        }

        try {
            const response = await apiService.post<RefundResult>("/payments/refund", {
                ...payload,
                idempotency_key: idempotencyKey,
            }, {
                headers: {
                    "Idempotency-Key": idempotencyKey,
                },
            });

            const refundData = response.data;
            // Razorpay accepted the refund but hasn't settled it yet (HTTP 202, still "submitted").
            const isPendingGateway =
                response.status === 202 ||
                refundData?.operation_status === "submitted" ||
                refundData?.status === "submitted";

            if (isPendingGateway) {
                // Gateway accepted but pending settlement:
                // PRESERVE intent in storage! Mark status: "pending_gateway"
                saveStoredIntent(storageKey, {
                    idempotency_key: idempotencyKey,
                    scope: storageKey,
                    payment_id: payload.payment_id,
                    razorpay_order_id: payload.razorpay_order_id,
                    amount: payload.amount,
                    amount_paise: payload.amount_paise,
                    reason: payload.reason,
                    status: "pending_gateway",
                    gateway_refund_id: refundData?.refund_id ?? undefined,
                    user_id: payload.user_id || existing?.user_id,
                    org_id: payload.org_id || existing?.org_id,
                    created_at: existing?.created_at || Date.now(),
                    updated_at: Date.now(),
                });
            } else if (response.success || response.status === 200) {
                // Definitive completion (HTTP 200, status: "processed")
                // Terminal outcome: retire intent from storage so subsequent partial refunds can proceed
                removeStoredIntent(storageKey);
            }

            return response;
        } catch (error: unknown) {
            // Fatal client errors (400, 422) where request was rejected without creating server intent:
            // e.g. amount exceeds balance, invalid params.
            // Retire from storage so user can correct the input.
            const httpStatus = (error as Partial<ApiError> | null)?.status;
            if (httpStatus === 400 || httpStatus === 422) {
                removeStoredIntent(storageKey);
            }
            // For transient errors (network timeouts, 408, 409, 429, 5xx):
            // DO NOT REMOVE FROM STORAGE. Leave intent in storage so retries reuse the key!
            throw error;
        }
    },

    getRefundIntent(
        paymentIdOrOrderId: number | string,
        isRazorpayOrderId = false,
        scopeOptions?: { userId?: string | number; orgId?: string | number }
    ): StoredRefundIntent | null {
        const payload: RefundScope = isRazorpayOrderId
            ? { razorpay_order_id: String(paymentIdOrOrderId) }
            : { payment_id: Number(paymentIdOrOrderId) };
        if (scopeOptions?.userId) payload.user_id = scopeOptions.userId;
        if (scopeOptions?.orgId) payload.org_id = scopeOptions.orgId;
        const scope = getRefundStorageKey(payload);
        return getStoredIntent(scope);
    },

    clearRefundIntent(
        paymentIdOrOrderId: number | string,
        isRazorpayOrderId = false,
        scopeOptions?: { userId?: string | number; orgId?: string | number }
    ) {
        const payload: RefundScope = isRazorpayOrderId
            ? { razorpay_order_id: String(paymentIdOrOrderId) }
            : { payment_id: Number(paymentIdOrOrderId) };
        if (scopeOptions?.userId) payload.user_id = scopeOptions.userId;
        if (scopeOptions?.orgId) payload.org_id = scopeOptions.orgId;
        const scope = getRefundStorageKey(payload);
        removeStoredIntent(scope);
    },

    clearAllRefundIntents(options?: { userId?: string | number; orgId?: string | number; all?: boolean }) {
        return clearRefundIntents(options || { all: true });
    },
};

export default PaymentAPI;
