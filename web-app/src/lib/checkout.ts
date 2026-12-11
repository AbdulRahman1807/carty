import type { ApiResponse } from '../api/apiService';
import type { VerifyPaymentResponse } from '../api/payment';
import { addressMetadataService, type CountryDetails } from '../services/addressMetadataService';
import type { Address, AddressPayload } from '../services/addressService';
import type { CartItem, CartSummary } from '../services/cartService';
import type { OrderQuote, PaymentMethod, PlaceOrderPayload, PreviewOrderPayload } from '../services/orderService';
import type { User } from '../types';
import { paiseToDecimal, toPaise } from './money';

/**
 * The rules of the checkout page that need no screen: what the shipping form holds and when it is
 * valid, what is asked of the API to price and to place the order, how a price is judged, and how
 * a finished payment is told to the customer. The page and its hooks (useShippingForm,
 * useOrderQuote, usePlaceOrder) only keep state and call these.
 */

export type CheckoutStep = 'shipping' | 'review';

/** What the customer has typed (or chosen) for where the order goes. */
export interface ShippingInfo {
  fullName: string;
  email: string;
  phone: string;
  country: string;
  address: string;
  city: string;
  state: string;
  zipCode: string;
}

/** A message for each field that has a problem, by field name. */
export type FieldErrors = Record<string, string>;

/** Shown when the quote's item prices differ from the cart's: the customer accepts the new total before ordering. */
export interface PriceChangeNotice {
  oldTotalPaise: number;
  newTotalPaise: number;
  acknowledged: boolean;
}

export const INITIAL_SHIPPING_INFO: ShippingInfo = {
  fullName: '',
  email: '',
  phone: '',
  country: 'IN',
  address: '',
  city: '',
  state: '',
  zipCode: '',
};

// --- the form, filled from an address ---------------------------------------------------------
// The three ways a form is filled differ on purpose, as they always have: the account's name,
// email and phone stand in for what an address lacks only when the first address is loaded and
// when a new address is started; choosing a saved address uses exactly what it holds.

const streetOf = (address: Address) => [address.address_line_1, address.address_line_2].filter(Boolean).join(', ');

/** The form for the address loaded when the page opens (the default one), with the account filling any gaps. */
export function shippingFromDefaultAddress(address: Address, user: Pick<User, 'name' | 'email' | 'phone'>): ShippingInfo {
  return {
    fullName: address.full_name || user.name || '',
    email: user.email || '',
    phone: address.phone_number || user.phone || '',
    country: (address.country || 'IN').toUpperCase(),
    address: streetOf(address),
    city: address.city || '',
    state: address.state || '',
    zipCode: address.postal_code || '',
  };
}

/** The form for a saved address the customer picked; the email is the account's, else what was typed. */
export function shippingFromChosenAddress(address: Address, accountEmail: string | undefined, typedEmail: string): ShippingInfo {
  return {
    fullName: address.full_name,
    email: accountEmail || typedEmail,
    phone: address.phone_number,
    country: (address.country || 'IN').toUpperCase(),
    address: streetOf(address),
    city: address.city,
    state: address.state || '',
    zipCode: address.postal_code || '',
  };
}

/** The form for an address typed from scratch: only who the customer is is filled in. */
export function shippingForNewAddress(user: Pick<User, 'name' | 'email' | 'phone'> | null): ShippingInfo {
  return {
    fullName: user?.name || '',
    email: user?.email || '',
    phone: user?.phone || '',
    country: 'IN',
    address: '',
    city: '',
    state: '',
    zipCode: '',
  };
}

/** The saved address the order is for, or undefined when the customer typed one. */
export function savedAddressId(selectedAddressId: number | null, useNewAddress: boolean): number | undefined {
  return selectedAddressId && !useNewAddress ? selectedAddressId : undefined;
}

// --- the form's rules --------------------------------------------------------------------------

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/** Every problem with the shipping form, by field. */
export function shippingErrors(info: ShippingInfo, countryDetails: CountryDetails | null): FieldErrors {
  const errors: FieldErrors = {};

  if (!info.fullName || info.fullName.trim().length < 2) {
    errors.fullName = 'Full Name must be at least 2 characters.';
  }

  if (!info.email || !EMAIL_PATTERN.test(info.email.trim())) {
    errors.email = 'Please provide a valid email address.';
  }

  const phoneValidation = addressMetadataService.validatePhone(info.country, info.phone);
  if (!phoneValidation.valid) {
    errors.phone = phoneValidation.error || 'Please provide a valid phone number.';
  }

  if (!info.address || info.address.trim().length < 3) {
    errors.address = 'Street address must be at least 3 characters.';
  }

  if (countryDetails?.subdivision_required && (!info.state || !info.state.trim())) {
    errors.state = `Please select a ${countryDetails.subdivision_label || 'state'}.`;
  }

  if (!info.city || info.city.trim().length < 2) {
    errors.city = 'City is required.';
  }

  const postalValidation = addressMetadataService.validatePostalCode(
    info.country,
    info.zipCode,
    countryDetails?.postal_required ?? true,
  );
  if (!postalValidation.valid) {
    errors.zipCode = postalValidation.error || 'Please provide a valid postal code.';
  }

  if (countryDetails && !countryDetails.delivery_supported) {
    errors.country = `Shipping is currently only available within India. Delivery to ${countryDetails.name} is unavailable.`;
  }

  return errors;
}

/** The PIN code and phone as they are sent to be priced: digits only for India, trimmed elsewhere. */
export function contactForQuote(info: ShippingInfo): { zipCode: string; phone: string } {
  const isIndia = info.country.toUpperCase() === 'IN';
  return {
    zipCode: isIndia ? info.zipCode.replace(/\D/g, '') : info.zipCode.trim(),
    phone: isIndia ? info.phone.replace(/\D/g, '') : info.phone.trim(),
  };
}

// --- what is asked of the API ------------------------------------------------------------------

const orderLines = (items: CartItem[]) =>
  items.map((item) => ({
    product_id: item.product_id,
    product_variant_id: item.product_variant_id ?? 0,
    quantity: item.quantity,
  }));

/** The request to price this cart for the address on the form, with or without a coupon. */
export function quoteRequest(
  items: CartItem[],
  info: ShippingInfo,
  addressId: number | undefined,
  contact: { zipCode: string; phone: string },
  coupon: string | null,
): PreviewOrderPayload {
  return {
    address_id: addressId,
    items: orderLines(items),
    shipping_address: {
      full_name: info.fullName.trim(),
      email: info.email.trim(),
      phone: contact.phone,
      address: info.address.trim(),
      city: info.city.trim(),
      state: info.state.trim(),
      zip_code: contact.zipCode,
      country: info.country.trim(),
    },
    coupon_code: coupon ?? undefined,
  };
}

/** The order to place: the total the customer saw (the server refuses the order if its own differs) and where it goes. */
export function placeOrderPayload(
  items: CartItem[],
  info: ShippingInfo,
  addressId: number | undefined,
  totalPaise: number,
  paymentMethod: PaymentMethod,
  couponCode: string | null,
): PlaceOrderPayload {
  return {
    order: {
      expected_total: paiseToDecimal(totalPaise),
      payment_method: paymentMethod,
      coupon_code: couponCode ?? undefined,
      address_id: addressId,
      shipping_address: {
        full_name: info.fullName.trim(),
        email: info.email.trim(),
        phone: info.phone.trim(),
        address: info.address.trim(),
        city: info.city.trim(),
        state: info.state.trim(),
        zip_code: info.zipCode.trim(),
        country: info.country.trim(),
      },
    },
    items: orderLines(items),
  };
}

/** A new address to save to the account after the order is placed. */
export function addressToSave(info: ShippingInfo, isFirstAddress: boolean): AddressPayload {
  return {
    full_name: info.fullName.trim(),
    phone_number: info.phone.trim(),
    address_line_1: info.address.trim(),
    city: info.city.trim(),
    state: info.state.trim() || undefined,
    postal_code: info.zipCode.trim() || undefined,
    country: info.country.trim(),
    address_type: 'shipping',
    is_default: isFirstAddress,
  };
}

// --- judging a price ---------------------------------------------------------------------------

export type QuoteVerdict =
  | { accepted: false; reason: 'unserviceable'; message: string }
  | { accepted: false; reason: 'zero_total' }
  | { accepted: true; priceChange: PriceChangeNotice | null };

/**
 * Whether a quote can be shown for review. It can't if the store doesn't deliver there, or if it
 * prices items that cost something below ₹1, the least that can be paid (the server refuses it too). When the items' prices differ from the cart's
 * estimate the customer has to accept the new total (a different delivery charge for the address
 * is not a price change: it shows in the breakdown).
 */
/** The least an order can total (PricingService::MINIMUM_TOTAL). */
export const MINIMUM_TOTAL_PAISE = 100;

export function judgeQuote(quote: OrderQuote, summary: CartSummary | null | undefined, zipCode: string): QuoteVerdict {
  if (quote.serviceable === false) {
    return {
      accepted: false,
      reason: 'unserviceable',
      message: quote.error_message || `Sorry, we don't deliver to PIN code ${zipCode} yet. Please enter a different delivery address.`,
    };
  }

  const quoteTotalPaise = toPaise(quote.total);
  const quoteSubtotalPaise = toPaise(quote.subtotal);

  if (quoteSubtotalPaise > 0 && quoteTotalPaise < MINIMUM_TOTAL_PAISE) {
    return { accepted: false, reason: 'zero_total' };
  }

  // The cart was priced at the store's prices when it loaded; if the items now cost
  // something else, the customer confirms the new total.
  if (summary && quoteSubtotalPaise !== toPaise(summary.subtotal)) {
    return {
      accepted: true,
      priceChange: { oldTotalPaise: toPaise(summary.total), newTotalPaise: quoteTotalPaise, acknowledged: false },
    };
  }
  return { accepted: true, priceChange: null };
}

// --- telling the customer how the payment went -------------------------------------------------

/** What to say, and what the confirmation page is told, once the gateway's payment has been verified with the server. */
export interface PaymentOutcome {
  toast: { level: 'info' | 'success' | 'warning'; message: string };
  confirmation: Record<string, boolean>;
}

export function paymentOutcome(verification: ApiResponse<VerifyPaymentResponse>): PaymentOutcome {
  if (verification.success && verification.data?.duplicate_payment) {
    return {
      toast: { level: 'info', message: 'This order was already paid. Your extra payment will be refunded to you.' },
      confirmation: { paymentSuccess: true, duplicatePayment: true },
    };
  }
  if (verification.success && verification.data?.processing) {
    return {
      toast: { level: 'info', message: 'Payment received. We are confirming it with the bank. This usually takes a moment.' },
      confirmation: { paymentProcessing: true },
    };
  }
  if (verification.success && !verification.data?.requires_review) {
    return {
      toast: { level: 'success', message: '🎉 Payment verified and order confirmed!' },
      confirmation: { paymentSuccess: true },
    };
  }
  return {
    toast: { level: 'warning', message: 'Payment requires review. Please check your order status.' },
    confirmation: { paymentReview: true },
  };
}

/**
 * Whether a finished order is confirmed (money received, or cash on delivery), so its items leave
 * the cart. A payment the bank is still confirming isn't yet: the receipt removes the items once
 * the order is paid.
 */
export function isOrderConfirmed(confirmation: Record<string, boolean>): boolean {
  return Boolean(confirmation.paymentSuccess || confirmation.paymentReview || confirmation.cashOnDelivery);
}

// --- the order summary -------------------------------------------------------------------------

export interface SummaryLine {
  key: string;
  product_name: string;
  variant_name?: string;
  quantity: number;
  total: string | number;
}

/** The sidebar's lines: the server's priced lines once quoted, else the cart's. */
export function summaryLines(quote: OrderQuote | null, items: CartItem[]): SummaryLine[] {
  return quote?.items
    ? quote.items.map((line, idx) => ({ key: `quote-${idx}`, product_name: line.product_name, variant_name: line.variant_name, quantity: line.quantity, total: line.total }))
    : items.map((line) => ({ key: `cart-${line.id}`, product_name: line.product_name, variant_name: line.variant_name, quantity: line.quantity, total: line.total }));
}
