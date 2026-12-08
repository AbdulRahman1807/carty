import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import type { Order } from '../api/order';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import type { RazorpaySuccessResponse } from '../types/razorpay';
import { apiErrorMessage } from '../utils/apiError';

/**
 * Paying for an order that was placed but not paid: Razorpay's window is opened for it, and
 * whatever happens the customer is told and `reloadOrders` reads the orders again. (Checkout's
 * first payment is usePlaceOrder.)
 */
export function useResumePayment(reloadOrders: () => Promise<void>) {
  const { user } = useAuth();
  const { config: storefront } = useStorefront();
  const [payingOrderId, setPayingOrderId] = useState<number | null>(null);

  const resumePayment = async (orderToPay: Order) => {
    if (!orderToPay || payingOrderId === orderToPay.id) return;
    setPayingOrderId(orderToPay.id);

    try {
      const paymentRes = await PaymentAPI.createOrder(orderToPay.id);
      if (!paymentRes.success || !paymentRes.data) {
        toast.error(paymentRes.message || 'Failed to initialize payment gateway. Please try again.');
        reloadOrders();
        return;
      }

      const paymentData = paymentRes.data;

      const isLoaded = await loadRazorpayScript();
      if (!isLoaded || !window.Razorpay) {
        toast.error('Unable to load payment gateway script. Please check your connection.');
        return;
      }

      const rzp = new window.Razorpay({
        key: paymentData.key_id,
        amount: paymentData.amount,
        currency: paymentData.currency,
        name: storefront?.store_name || 'Carty Store',
        description: `Order #${paymentData.order_number}`,
        order_id: paymentData.razorpay_order_id,
        prefill: {
          name: orderToPay.shipping_address?.full_name || user?.name || '',
          email: orderToPay.shipping_address?.email || user?.email || '',
          contact: orderToPay.shipping_address?.phone || '',
        },
        theme: {
          color: storefront?.colors?.primary || '#4f46e5',
        },
        handler: async (response: RazorpaySuccessResponse) => {
          try {
            const verifyRes = await PaymentAPI.verify({
              order_id: paymentData.order_id,
              razorpay_order_id: response.razorpay_order_id,
              razorpay_payment_id: response.razorpay_payment_id,
              razorpay_signature: response.razorpay_signature,
            });

            if (verifyRes.success) {
              toast.success('🎉 Payment verified successfully and order confirmed!');
            } else {
              toast.warning('Payment is being reviewed by the merchant.');
            }
            await reloadOrders();
          } catch {
            toast.error('Payment verification failed. Please refresh order status.');
            await reloadOrders();
          }
        },
        modal: {
          ondismiss: () => {
            toast.info('Payment window was dismissed.');
          },
        },
      });

      rzp.open();
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, 'Could not initiate payment.'));
    } finally {
      setPayingOrderId(null);
    }
  };

  return { payingOrderId, resumePayment };
}
