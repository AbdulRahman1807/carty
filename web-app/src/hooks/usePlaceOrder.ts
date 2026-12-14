import { useState } from 'react';
import { useNavigate } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import { ROUTES, getOrderConfirmationRoute } from '../config/routes.constants';
import { useAuth } from '../contexts/useAuth';
import { useCart } from '../contexts/useCart';
import { addressToSave, isOrderConfirmed, placeOrderPayload } from '../lib/checkout';
import { addressService } from '../services/addressService';
import { orderService, type PlacedOrder } from '../services/orderService';
import { apiErrorMessage } from '../utils/apiError';
import type { OrderQuoteState } from './useOrderQuote';
import { useRazorpayPayment } from './useRazorpayPayment';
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
  const takePayment = useRazorpayPayment();
  const navigate = useNavigate();
  const [placingOrder, setPlacingOrder] = useState(false);

  const { shippingInfo, countryDetails } = shipping;
  const { authoritativeQuote, totalPaise, subtotalShownPaise, priceChangeNotice } = quote;

  // Takes the payment for the placed order. The order stays unpaid if the gateway can't be started
  // (the customer can pay from the receipt). The button stays busy until the payment window is
  // done with, so the order can't be placed twice; however it ends, the customer lands on the
  // confirmation page with what happened.
  const takeOnlinePayment = (createdOrder: PlacedOrder, goToConfirmation: (stateExtras?: Record<string, boolean>) => void) =>
    takePayment({
      orderId: createdOrder.id,
      guestToken: createdOrder.guest_token,
      prefill: { name: shippingInfo.fullName, email: shippingInfo.email, contact: shippingInfo.phone },
      onEnd: (end) => {
        switch (end.kind) {
          case 'not_started':
            if (end.reason === 'gateway') {
              toast.warning(`${end.message ? `${end.message} ` : 'Order created, but payment gateway could not be initialized. '}You can complete payment on your receipt.`);
              goToConfirmation({ paymentInitializationFailed: true });
            } else {
              toast.warning('Order created, but payment gateway script could not load. You can complete payment on your receipt.');
              goToConfirmation({ gatewayScriptLoadFailed: true });
            }
            return;
          case 'dismissed':
            toast.info('Payment window was dismissed. You can complete payment on your receipt.');
            goToConfirmation({ paymentDismissed: true });
            return;
          case 'verify_failed':
            goToConfirmation({ paymentVerifyError: true });
            return;
          case 'verified':
            goToConfirmation(end.confirmation);
        }
      },
    });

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
