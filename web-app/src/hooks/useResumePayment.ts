import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { useAuth } from '../contexts/useAuth';
import { useRazorpayPayment } from './useRazorpayPayment';

/** The order being paid: its id, and who to fill Razorpay's form with. */
interface PayableOrder {
  id: number;
  shipping_address?: { full_name?: string; email?: string; phone?: string };
}

/**
 * Paying for an order that was placed but not paid, from the account or the receipt (checkout's
 * first payment is usePlaceOrder; both go through useRazorpayPayment). However it ends the
 * customer is told, and `reload` reads the order(s) again. `getGuestToken` is a guest's order
 * token; `onPaymentPending` hears that the bank is still confirming the payment, or that it
 * couldn't be checked, so the page doesn't offer to pay again.
 */
export function useResumePayment(
  reload: () => Promise<void>,
  { getGuestToken, onPaymentPending }: { getGuestToken?: () => string | undefined; onPaymentPending?: () => void } = {},
) {
  const { user } = useAuth();
  const takePayment = useRazorpayPayment();
  const [payingOrderId, setPayingOrderId] = useState<number | null>(null);

  const resumePayment = async (orderToPay: PayableOrder) => {
    if (payingOrderId === orderToPay.id) return;
    setPayingOrderId(orderToPay.id);

    try {
      await takePayment({
        orderId: orderToPay.id,
        guestToken: getGuestToken?.(),
        prefill: {
          name: orderToPay.shipping_address?.full_name || user?.name,
          email: orderToPay.shipping_address?.email || user?.email,
          contact: orderToPay.shipping_address?.phone,
        },
        onEnd: async (end) => {
          switch (end.kind) {
            case 'not_started':
              if (end.reason === 'script') {
                toast.error('Unable to load payment gateway script. Please check your connection.');
                return;
              }
              toast.error(end.message || 'Failed to initialize payment gateway. Please try again.');
              await reload();
              return;
            case 'dismissed':
              toast.info('Payment window was dismissed.');
              return;
            case 'verify_failed':
              onPaymentPending?.();
              await reload();
              return;
            case 'verified':
              if (end.confirmation.paymentProcessing) onPaymentPending?.();
              await reload();
          }
        },
      });
    } finally {
      setPayingOrderId(null);
    }
  };

  return { payingOrderId, resumePayment };
}
