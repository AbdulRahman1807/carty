import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { useCart } from '../contexts/useCart';
import { useStorefront } from '../contexts/useStorefront';
import { judgeQuote, quoteRequest, type PriceChangeNotice, type ShippingInfo } from '../lib/checkout';
import { toPaise } from '../lib/money';
import { orderService, type OrderQuote, type PaymentMethod } from '../services/orderService';
import { apiErrorMessage } from '../utils/apiError';

/** How asking for the review's price went; only 'ready' lets the customer on to the review. */
export type ReviewQuoteResult =
  | { status: 'ready' }
  /** The store does not deliver there: the message belongs on the PIN field. */
  | { status: 'unserviceable'; message: string }
  /** Refused or failed, and already told to the customer. */
  | { status: 'refused' };

/**
 * What the order costs: the server's quote for the cart and the delivery address, the discount
 * code the server accepted, whether item prices changed since the cart was priced, how the
 * customer pays, and every amount shown (the server's, never added up in the browser).
 *
 * shippingInfo and addressId are the shipping step's (useShippingForm); they are only read.
 */
export function useOrderQuote({ shippingInfo, addressId }: { shippingInfo: ShippingInfo; addressId: number | undefined }) {
  const { items, summary } = useCart();
  const { config: storefront } = useStorefront();
  const [validatingQuote, setValidatingQuote] = useState(false);
  // The server's price for this cart and address. Amounts are exact decimal strings.
  const [authoritativeQuote, setAuthoritativeQuote] = useState<OrderQuote | null>(null);
  const [paymentMethod, setPaymentMethod] = useState<PaymentMethod>('online');
  // A discount code the server accepted for this order: sent with every quote and with the order.
  const [couponCode, setCouponCode] = useState<string | null>(null);
  const [couponInput, setCouponInput] = useState('');
  const [couponError, setCouponError] = useState<string | null>(null);
  const [applyingCoupon, setApplyingCoupon] = useState(false);
  const [priceChangeNotice, setPriceChangeNotice] = useState<PriceChangeNotice | null>(null);

  // The customer accepts the changed total, or leaves it behind by going back to the address.
  const acceptPriceChange = () => setPriceChangeNotice(prev => prev ? { ...prev, acknowledged: true } : null);
  const clearPriceChange = () => setPriceChangeNotice(null);

  // Every amount shown is the server's: the cart's estimate (CartSummary) until the delivery
  // address is priced, then the quote for that address. The browser adds nothing up.
  const shown = authoritativeQuote ?? summary;
  const subtotalShownPaise = toPaise(shown?.subtotal);
  const shippingPaise = toPaise(shown?.shipping_fee);
  const taxPaise = toPaise(shown?.tax);
  const discountPaise = toPaise(authoritativeQuote?.discount);
  const totalPaise = toPaise(shown?.total);
  // Indian B2C prices are GST-inclusive by default: GST is contained in prices, not added on top.
  const taxIsInclusive = shown?.tax_inclusive ?? (storefront?.policies?.prices_include_tax !== false);

  // Applies a code (or removes it, with null) by pricing the order again: the server checks the
  // code and every amount shown comes from it.
  const applyCoupon = async (code: string | null) => {
    setApplyingCoupon(true);
    setCouponError(null);
    try {
      const res = await orderService.previewOrder(
        quoteRequest(items, shippingInfo, addressId, { zipCode: shippingInfo.zipCode, phone: shippingInfo.phone }, code),
      );
      const quote = res.data;
      if (!res.success || !quote) {
        setCouponError(res.message || "This code couldn't be applied.");
        return;
      }
      setAuthoritativeQuote(quote);
      if (!quote.cash_on_delivery?.available) setPaymentMethod('online');
      setPriceChangeNotice((notice) => (notice ? { ...notice, newTotalPaise: toPaise(quote.total) } : notice));
      setCouponCode(code);
      setCouponInput('');
    } catch (err: unknown) {
      setCouponError(apiErrorMessage(err, "This code couldn't be applied."));
    } finally {
      setApplyingCoupon(false);
    }
  };

  // Prices the order for the address on the form, with the PIN and phone as they are sent.
  const reviewQuote = async (contact: { zipCode: string; phone: string }): Promise<ReviewQuoteResult> => {
    setValidatingQuote(true);
    try {
      const quoteRes = await orderService.previewOrder(quoteRequest(items, shippingInfo, addressId, contact, couponCode));

      if (!quoteRes.success || !quoteRes.data) {
        const errorMsg = quoteRes.message || 'Unable to quote pricing for current items.';
        toast.error(errorMsg);
        return { status: 'refused' };
      }

      const quote = quoteRes.data;
      const verdict = judgeQuote(quote, summary, contact.zipCode);

      if (!verdict.accepted) {
        if (verdict.reason === 'unserviceable') {
          toast.error(verdict.message);
          setAuthoritativeQuote(null);
          setPriceChangeNotice(null);
          return { status: 'unserviceable', message: verdict.message };
        }
        toast.error('Store pricing calculation returned an invalid zero total. Please review your cart.');
        setAuthoritativeQuote(null);
        setPriceChangeNotice(null);
        return { status: 'refused' };
      }

      setAuthoritativeQuote(quote);
      // A new address or total can take cash on delivery off the table.
      if (!quote.cash_on_delivery?.available) setPaymentMethod('online');
      setPriceChangeNotice(verdict.priceChange);
      return { status: 'ready' };
    } catch (err: unknown) {
      const message = apiErrorMessage(err, 'Failed to verify current store pricing. Please check your cart.');
      if (couponCode) {
        // The code may have stopped working (expired, used up); it's removed so the customer can go on.
        setCouponCode(null);
        const reason = message.replace(/\.?$/, '.');
        setCouponError(`${couponCode} was removed: ${reason}`);
        toast.error(`Coupon ${couponCode} was removed: ${reason} Continue again to see the new total.`);
      } else {
        toast.error(message);
      }
      return { status: 'refused' };
    } finally {
      setValidatingQuote(false);
    }
  };

  return {
    authoritativeQuote,
    paymentMethod,
    setPaymentMethod,
    couponCode,
    couponInput,
    setCouponInput,
    couponError,
    applyingCoupon,
    priceChangeNotice,
    acceptPriceChange,
    clearPriceChange,
    validatingQuote,
    applyCoupon,
    reviewQuote,
    subtotalShownPaise,
    shippingPaise,
    taxPaise,
    discountPaise,
    totalPaise,
    taxIsInclusive,
  };
}

/** What useOrderQuote returns: the order's price and how it is paid. */
export type OrderQuoteState = ReturnType<typeof useOrderQuote>;
