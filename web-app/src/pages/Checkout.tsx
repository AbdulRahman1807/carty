import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import CheckoutHero from '../components/checkout/CheckoutHero';
import CheckoutSteps from '../components/checkout/CheckoutSteps';
import OrderSummary from '../components/checkout/OrderSummary';
import ReviewStep from '../components/checkout/ReviewStep';
import ShippingStep from '../components/checkout/ShippingStep';
import StepActions from '../components/checkout/StepActions';
import { ROUTES } from '../config/routes.constants';
import { useAuth } from '../contexts/useAuth';
import { useCart } from '../contexts/useCart';
import { useOrderQuote } from '../hooks/useOrderQuote';
import { usePlaceOrder } from '../hooks/usePlaceOrder';
import { useShippingForm } from '../hooks/useShippingForm';
import { contactForQuote, summaryLines, type CheckoutStep } from '../lib/checkout';

/**
 * Checkout: where the order goes (shipping), then a last look at it and how it is paid (review).
 * The page holds the current step and joins the three parts of the flow, each a hook with its own
 * state: useShippingForm (the address), useOrderQuote (the price) and usePlaceOrder (the order
 * and its payment). What is shown is in components/checkout; the rules are in lib/checkout.
 */
export default function Checkout() {
  const [currentStep, setCurrentStep] = useState<CheckoutStep>('shipping');
  const { items, cart } = useCart();
  const { user } = useAuth();
  const navigate = useNavigate();

  useEffect(() => {
    if (items.some(i => i.is_available === false) || cart?.has_unavailable_items) {
      toast.error('One or more items in your cart are no longer available. Please review your cart.');
      navigate(ROUTES.CART);
    }
  }, [items, cart, navigate]);

  const shipping = useShippingForm();
  const quote = useOrderQuote({ shippingInfo: shipping.shippingInfo, addressId: shipping.addressId });
  const { placingOrder, handlePlaceOrder } = usePlaceOrder({ shipping, quote, onShippingNeeded: () => setCurrentStep('shipping') });

  const handleShippingSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (items.some(i => i.is_available === false) || cart?.has_unavailable_items) {
      toast.error('One or more items in your cart are no longer available. Please review your cart.');
      navigate(ROUTES.CART);
      return;
    }

    if (!shipping.validateShipping()) {
      return;
    }

    const contact = contactForQuote(shipping.shippingInfo);
    shipping.setShippingInfo((current) => ({
      ...current,
      zipCode: contact.zipCode,
      phone: contact.phone,
    }));

    const result = await quote.reviewQuote(contact);
    if (result.status === 'ready') {
      setCurrentStep('review');
    } else if (result.status === 'unserviceable') {
      shipping.setFieldErrors(prev => ({ ...prev, zipCode: result.message }));
    }
  };

  // Going back to the address forgets a total the customer had accepted: it is priced again.
  const handleEditShipping = () => {
    quote.clearPriceChange();
    setCurrentStep('shipping');
  };

  // The same buttons are shown below the form on small screens and in the summary on large ones.
  const stepActions = (sidebar = false) => (
    <StepActions
      step={currentStep}
      sidebar={sidebar}
      validatingQuote={quote.validatingQuote}
      applyingCoupon={quote.applyingCoupon}
      placingOrder={placingOrder}
      priceChangeNotice={quote.priceChangeNotice}
      onBack={handleEditShipping}
      onPlaceOrder={handlePlaceOrder}
    />
  );

  return (
    <div className="min-h-screen bg-gray-50">
      <CheckoutHero />

      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-8">
        <CheckoutSteps currentStep={currentStep} />

        <div className="grid lg:grid-cols-12 gap-8 lg:gap-12">
          <div className="lg:col-span-8">
            {currentStep === 'shipping' && (
              <ShippingStep shipping={shipping} signedIn={Boolean(user)} onSubmit={handleShippingSubmit} actions={stepActions()} />
            )}
            {currentStep === 'review' && (
              <ReviewStep shipping={shipping} quote={quote} onEdit={handleEditShipping} actions={stepActions()} />
            )}
          </div>

          <div className="lg:col-span-4 block mt-8 lg:mt-0">
            <OrderSummary
              step={currentStep}
              itemCount={items.length}
              lines={summaryLines(quote.authoritativeQuote, items)}
              quote={quote}
              signedIn={Boolean(user)}
              placingOrder={placingOrder}
              actions={stepActions(true)}
            />
          </div>
        </div>
      </div>
    </div>
  );
}
