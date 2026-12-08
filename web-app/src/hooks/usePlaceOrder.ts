import { useState } from 'react';
import { useNavigate } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import { ROUTES, getOrderConfirmationRoute } from '../config/routes.constants';
import { useAuth } from '../contexts/useAuth';
import { useCart } from '../contexts/useCart';
import { useStorefront } from '../contexts/useStorefront';
import { addressToSave, isOrderConfirmed, paymentOutcome, placeOrderPayload } from '../lib/checkout';
import { addressService } from '../services/addressService';
import { orderService, type PlacedOrder } from '../services/orderService';
import type { RazorpaySuccessResponse } from '../types/razorpay';
import { apiErrorMessage } from '../utils/apiError';
import type { OrderQuoteState } from './useOrderQuote';
import type { ShippingFormState } from './useShippingForm';

/**
 * Placing the order and, for an online payment, taking it: the order is created, the address is
 * saved if the customer asked, then either a cash-on-delivery order is confirmed or Razorpay's
 * window is opened, and whatever happens the customer lands on the order's confirmation page with
 * what happened. `shipping` and `quote` are the other steps' state (useShippingForm,
 * useOrderQuote); they are only read. onShippingNeeded takes the customer back to the shipping step.
 */
export function usePlaceOrder({ shipping, quote, onShippingNeeded }: {
  shipping: ShippingFormState;
  quote: OrderQuoteState;
  onShippingNeeded: () => void;
}) {
  const { items, cart, removePurchasedItems } = useCart();
  const { user } = useAuth();
  const { config: storefront, organization } = useStorefront();
  const navigate = useNavigate();
  const [placingOrder, setPlacingOrder] = useState(false);

  const { shippingInfo, countryDetails } = shipping;
  const { authoritativeQuote, totalPaise, subtotalShownPaise, priceChangeNotice } = quote;

  // Opens Razorpay for the placed order. The order stays unpaid if the gateway can't be started
  // (the customer can pay from the receipt), and the page doesn't wait for the payment window:
  // its handler and its dismissal take the customer to the confirmation page.
  const takeOnlinePayment = async (createdOrder: PlacedOrder, goToConfirmation: (stateExtras?: Record<string, boolean>) => void) => {
    const guestToken = createdOrder.guest_token;

    // Step 1: Initiate Razorpay payment order
    const paymentRes = await PaymentAPI.createOrder(createdOrder.id, guestToken);
    if (!paymentRes.success || !paymentRes.data) {
      toast.warning('Order created, but payment gateway could not be initialized. You can complete payment on your receipt.');
      goToConfirmation({ paymentInitializationFailed: true });
      return;
    }

    const paymentData = paymentRes.data;

    // Step 2: Load Razorpay checkout script
    const isLoaded = await loadRazorpayScript();
    if (!isLoaded || !window.Razorpay) {
      toast.warning('Order created, but payment gateway script could not load. You can complete payment on your receipt.');
      goToConfirmation({ gatewayScriptLoadFailed: true });
      return;
    }

    // Step 3: Open Razorpay checkout modal
    const rzp = new window.Razorpay({
      key: paymentData.key_id,
      amount: paymentData.amount,
      currency: paymentData.currency,
      name: storefront?.store_name || organization?.name || 'Carty Store',
      description: `Order #${paymentData.order_number}`,
      order_id: paymentData.razorpay_order_id,
      prefill: {
        name: shippingInfo.fullName,
        email: shippingInfo.email,
        contact: shippingInfo.phone,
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
            guest_token: guestToken,
          });

          const outcome = paymentOutcome(verifyRes);
          toast[outcome.toast.level](outcome.toast.message);
          goToConfirmation(outcome.confirmation);
        } catch {
          toast.error('Payment verification encountered an issue. Please verify status on your receipt.');
          goToConfirmation({ paymentVerifyError: true });
        }
      },
      modal: {
        ondismiss: () => {
          toast.info('Payment window was dismissed. You can complete payment on your receipt.');
          goToConfirmation({ paymentDismissed: true });
        },
      },
    });

    rzp.open();
  };

  const handlePlaceOrder = async () => {
    if (items.length === 0) {
      toast.error('Your cart is empty.');
      return;
    }

    if (items.some(i => i.is_available === false) || cart?.has_unavailable_items) {
      toast.error('One or more items in your cart are no longer available. Please review your cart.');
      navigate(ROUTES.CART);
      return;
    }

    if (countryDetails && !countryDetails.delivery_supported) {
      toast.error(`Shipping is currently only available within India. Delivery to ${countryDetails.name} is unavailable.`);
      onShippingNeeded();
      return;
    }

    if (!authoritativeQuote || authoritativeQuote.serviceable === false) {
      toast.error('Delivery is not serviceable for this address. Please update your shipping details.');
      onShippingNeeded();
      return;
    }

    if (totalPaise <= 0 && subtotalShownPaise > 0) {
      toast.error('Order total cannot be zero when items have a non-zero value. Please review your cart.');
      return;
    }

    if (priceChangeNotice && !priceChangeNotice.acknowledged) {
      toast.error('Please acknowledge the updated order total before placing your order.');
      return;
    }

    setPlacingOrder(true);
    try {
      // The server prices the order itself and refuses it if the total differs from the one sent.
      const res = await orderService.placeOrder(
        placeOrderPayload(items, shippingInfo, shipping.addressId, totalPaise, quote.paymentMethod, quote.couponCode),
      );
      const createdOrder = res.data;

      if (res.success && createdOrder?.id) {
        const typedNewAddress = !shipping.selectedAddressId || shipping.useNewAddress;
        if (user && shipping.saveAddress && typedNewAddress) {
          // The order is placed either way; a failed save only costs retyping it next time.
          addressService.createAddress(addressToSave(shippingInfo, shipping.savedAddresses.length === 0))
            .catch(() => toast.warning("Your order is placed, but the address couldn't be saved to your account."));
        }
        const guestToken = createdOrder.guest_token;
        const targetOrderNumber = createdOrder.order_number || String(createdOrder.id);

        // Store guest token in tab-scoped sessionStorage for page refresh resilience
        if (guestToken && typeof window !== 'undefined') {
          try {
            sessionStorage.setItem(`guest_order_token_${targetOrderNumber}`, guestToken);
          } catch {
            // Ignore storage restrictions
          }
        }

        // Helper to transition to confirmation page cleanly. The cart is kept unless money was
        // received: an abandoned, failed or unconfirmed payment must not cost the customer their
        // cart (they can retry from the receipt, and the receipt removes the items once paid).
        const purchasedItems = items.map(item => ({
          product_variant_id: item.product_variant_id ?? null,
          quantity: item.quantity,
        }));
        const goToConfirmation = (stateExtras: Record<string, boolean> = {}) => {
          // A cash-on-delivery order is confirmed when placed, like a paid one.
          if (isOrderConfirmed(stateExtras)) {
            void removePurchasedItems(targetOrderNumber, purchasedItems);
          }
          navigate(getOrderConfirmationRoute(targetOrderNumber), {
            state: {
              orderId: createdOrder.id,
              orderNumber: targetOrderNumber,
              guestToken,
              ...stateExtras,
            },
          });
        };

        if (createdOrder.payment_method === 'cash_on_delivery') {
          toast.success('Order confirmed! Pay in cash when it arrives.');
          goToConfirmation({ cashOnDelivery: true });
          return;
        }

        await takeOnlinePayment(createdOrder, goToConfirmation);
      }
    } catch (error: unknown) {
      // apiService's message already joins the server's errors list.
      toast.error(apiErrorMessage(error, 'Failed to place order. Please try again.'));
    } finally {
      setPlacingOrder(false);
    }
  };

  return { placingOrder, handlePlaceOrder };
}
