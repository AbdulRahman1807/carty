import { useCallback } from 'react';
import { toast } from 'react-toastify/unstyled';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import { useStorefront } from '../contexts/useStorefront';
import { paymentOutcome } from '../lib/checkout';
import type { RazorpaySuccessResponse } from '../types/razorpay';
import { apiErrorMessage } from '../utils/apiError';

/** How taking a payment ended. The page decides what follows (where to go, what to reload). */
export type PaymentEnd =
  /** The gateway order couldn't be made (`message` is the server's reason, if it gave one), or Razorpay's script didn't load. */
  | { kind: 'not_started'; reason: 'gateway' | 'script'; message?: string }
  | { kind: 'dismissed' }
  /** The server answered the payment check; the customer has been told what it said. */
  | { kind: 'verified'; confirmation: Record<string, boolean> }
  /** Razorpay took the payment but the check couldn't be made; the customer has been told not to pay again. */
  | { kind: 'verify_failed' };

export interface PaymentRequest {
  orderId: number;
  /** A guest's order token, sent with both requests. */
  guestToken?: string;
  prefill: { name?: string; email?: string; contact?: string };
  onEnd: (end: PaymentEnd) => void | Promise<void>;
}

export const VERIFY_FAILED_MESSAGE =
  "We couldn't confirm your payment yet. If you were charged, don't pay again: your order updates once the bank confirms it.";

/**
 * Taking an online payment for a placed order, the same way from checkout, the receipt and the
 * account: the server's gateway order is fetched (or reused), Razorpay's window is opened, and the
 * payment is checked with the server, whose answer is told through paymentOutcome. The returned
 * function resolves once the payment has ended (onEnd has run), so a caller can keep its button
 * disabled for as long as the window is open and the payment is being checked.
 */
export function useRazorpayPayment() {
  const { config: storefront, organization } = useStorefront();

  return useCallback(async ({ orderId, guestToken, prefill, onEnd }: PaymentRequest): Promise<void> => {
    let gatewayOrder;
    try {
      const created = await PaymentAPI.createOrder(orderId, guestToken);
      if (!created.success || !created.data) {
        await onEnd({ kind: 'not_started', reason: 'gateway', message: created.message || undefined });
        return;
      }
      gatewayOrder = created.data;
    } catch (error: unknown) {
      await onEnd({ kind: 'not_started', reason: 'gateway', message: apiErrorMessage(error, '') || undefined });
      return;
    }

    if (!(await loadRazorpayScript()) || !window.Razorpay) {
      await onEnd({ kind: 'not_started', reason: 'script' });
      return;
    }

    const Razorpay = window.Razorpay;
    await new Promise<void>((resolve, reject) => {
      // The payment ends once. Closing the window while a payment is being verified (the window is
      // closed by Razorpay once it succeeds, and a customer can close it too) must not replace
      // the answer to the verification with "dismissed".
      let ended = false;
      let paid = false;
      const end = async (result: PaymentEnd) => {
        if (ended) return;
        ended = true;
        try {
          await onEnd(result);
          resolve();
        } catch (error) {
          reject(error);
        }
      };

      const checkout = new Razorpay({
        key: gatewayOrder.key_id,
        amount: gatewayOrder.amount,
        currency: gatewayOrder.currency,
        name: storefront?.store_name || organization?.name || 'Carty Store',
        description: `Order #${gatewayOrder.order_number}`,
        order_id: gatewayOrder.razorpay_order_id,
        prefill: { name: prefill.name || '', email: prefill.email || '', contact: prefill.contact || '' },
        theme: { color: storefront?.colors?.primary || '#4f46e5' },
        handler: async (response: RazorpaySuccessResponse) => {
          paid = true;
          let verification;
          try {
            verification = await PaymentAPI.verify({
              order_id: gatewayOrder.order_id,
              razorpay_order_id: response.razorpay_order_id,
              razorpay_payment_id: response.razorpay_payment_id,
              razorpay_signature: response.razorpay_signature,
              guest_token: guestToken,
            });
          } catch {
            toast.error(VERIFY_FAILED_MESSAGE);
            await end({ kind: 'verify_failed' });
            return;
          }
          const outcome = paymentOutcome(verification);
          toast[outcome.toast.level](outcome.toast.message);
          await end({ kind: 'verified', confirmation: outcome.confirmation });
        },
        modal: {
          ondismiss: () => { if (!paid) void end({ kind: 'dismissed' }); },
        },
      });
      checkout.open();
    });
  }, [storefront, organization]);
}
