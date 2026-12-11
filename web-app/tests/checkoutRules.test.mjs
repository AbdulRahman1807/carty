// The checkout page's rules that need no screen (src/lib/checkout.ts): what the shipping form
// holds and when it is valid, what is asked of the API, how a price is judged, and how a finished
// payment is told to the customer.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const {
  INITIAL_SHIPPING_INFO, shippingFromDefaultAddress, shippingFromChosenAddress, shippingForNewAddress, savedAddressId,
  shippingErrors, contactForQuote, quoteRequest, placeOrderPayload, addressToSave, judgeQuote, paymentOutcome,
  isOrderConfirmed, summaryLines,
} = await import('../src/lib/checkout.ts');

const address = (overrides = {}) => ({
  id: 5, full_name: 'Asha Rao', phone_number: '9876543210', address_line_1: '12 MG Road', address_line_2: 'Flat 4',
  city: 'Mumbai', state: 'Maharashtra', postal_code: '400001', country: 'in', is_default: true, address_type: 'shipping',
  ...overrides,
});
const form = (overrides = {}) => ({
  fullName: 'Asha Rao', email: 'asha@example.com', phone: '98765 43210', country: 'IN', address: '12 MG Road',
  city: 'Mumbai', state: 'Maharashtra', zipCode: '400001', ...overrides,
});
const india = { code: 'IN', name: 'India', delivery_supported: true, subdivision_required: true, subdivision_label: 'State', postal_required: true };
const items = [{ id: 1, product_id: 7, product_variant_id: 70, product_name: 'Tee', variant_name: 'M', quantity: 2, price: '250', total: '500.00' }];

describe('The shipping form, filled from an address', () => {
  it('starts empty, in India', () => {
    assert.deepEqual(INITIAL_SHIPPING_INFO, { fullName: '', email: '', phone: '', country: 'IN', address: '', city: '', state: '', zipCode: '' });
  });

  it("loads the default address with the account filling what it lacks", () => {
    const user = { name: 'Account Name', email: 'me@example.com', phone: '9000000000' };
    assert.deepEqual(shippingFromDefaultAddress(address(), user), {
      fullName: 'Asha Rao', email: 'me@example.com', phone: '9876543210', country: 'IN', address: '12 MG Road, Flat 4',
      city: 'Mumbai', state: 'Maharashtra', zipCode: '400001',
    });
    const bare = shippingFromDefaultAddress(address({ full_name: '', phone_number: '', address_line_2: null, city: '', state: null, postal_code: null, country: '' }), user);
    assert.deepEqual(bare, { fullName: 'Account Name', email: 'me@example.com', phone: '9000000000', country: 'IN', address: '12 MG Road', city: '', state: '', zipCode: '' });
  });

  it('uses exactly what a chosen saved address holds, with the account email else the typed one', () => {
    const chosen = shippingFromChosenAddress(address({ full_name: '', phone_number: '' }), 'me@example.com', 'typed@example.com');
    assert.equal(chosen.fullName, '', 'no fallback to the account here');
    assert.equal(chosen.phone, '');
    assert.equal(chosen.email, 'me@example.com');
    assert.equal(shippingFromChosenAddress(address(), undefined, 'typed@example.com').email, 'typed@example.com');
    assert.equal(shippingFromChosenAddress(address({ state: null, postal_code: null }), 'a@b.co', '').state, '');
  });

  it('starts a new address with only who the customer is', () => {
    assert.deepEqual(shippingForNewAddress({ name: 'Asha', email: 'a@b.co', phone: '1' }), { ...INITIAL_SHIPPING_INFO, fullName: 'Asha', email: 'a@b.co', phone: '1' });
    assert.deepEqual(shippingForNewAddress(null), INITIAL_SHIPPING_INFO);
  });

  it('sends a saved address by its id only while one is selected', () => {
    assert.equal(savedAddressId(5, false), 5);
    assert.equal(savedAddressId(5, true), undefined);
    assert.equal(savedAddressId(null, false), undefined);
  });
});

describe('The shipping form rules', () => {
  it('accepts a complete Indian address', () => {
    assert.deepEqual(shippingErrors(form(), india), {});
  });

  it('names each problem by field, with its message', () => {
    const errors = shippingErrors(form({ fullName: ' A ', email: 'nope', phone: '12', address: 'ab', city: ' ', state: '', zipCode: '12' }), india);
    assert.deepEqual(errors, {
      fullName: 'Full Name must be at least 2 characters.',
      email: 'Please provide a valid email address.',
      phone: 'Phone number must be a valid 10-digit Indian mobile number',
      address: 'Street address must be at least 3 characters.',
      state: 'Please select a State.',
      city: 'City is required.',
      zipCode: 'PIN code must be a valid 6-digit Indian postal code',
    });
  });

  it('asks for a state only where the country needs one, and for a PIN unless the country says it is optional', () => {
    assert.equal(shippingErrors(form({ state: '' }), { ...india, subdivision_required: false }).state, undefined);
    assert.equal(shippingErrors(form({ state: '' }), null).state, undefined, 'before the country is known');
    assert.equal(shippingErrors(form({ zipCode: '' }), { ...india, postal_required: false }).zipCode, undefined);
    assert.equal(shippingErrors(form({ zipCode: '' }), null).zipCode, 'PIN code is required', 'required until the country says otherwise');
    assert.equal(shippingErrors(form({ state: '' }), { ...india, subdivision_label: null }).state, 'Please select a state.');
  });

  it('refuses a country the store does not deliver to', () => {
    const errors = shippingErrors(form({ country: 'US', phone: '2025550123', zipCode: '73301' }), { ...india, code: 'US', name: 'United States', delivery_supported: false });
    assert.equal(errors.country, 'Shipping is currently only available within India. Delivery to United States is unavailable.');
  });
});

describe('What is sent to price and to place the order', () => {
  it('prices with the PIN and phone as digits for India and trimmed elsewhere', () => {
    assert.deepEqual(contactForQuote(form({ zipCode: '400 001', phone: '+91 98765-43210' })), { zipCode: '400001', phone: '919876543210' });
    assert.deepEqual(contactForQuote(form({ country: 'us', zipCode: ' 73301-1234 ', phone: ' +1 202 555 0123 ' })), { zipCode: '73301-1234', phone: '+1 202 555 0123' });
  });

  it('builds the price request from the trimmed form, the cart lines and the coupon', () => {
    const request = quoteRequest(items, form({ fullName: ' Asha ', address: ' 12 MG Road ' }), 5, { zipCode: '400001', phone: '9876543210' }, 'SAVE10');
    assert.deepEqual(request, {
      address_id: 5,
      items: [{ product_id: 7, product_variant_id: 70, quantity: 2 }],
      shipping_address: {
        full_name: 'Asha', email: 'asha@example.com', phone: '9876543210', address: '12 MG Road', city: 'Mumbai',
        state: 'Maharashtra', zip_code: '400001', country: 'IN',
      },
      coupon_code: 'SAVE10',
    });
    assert.equal(quoteRequest(items, form(), undefined, { zipCode: '1', phone: '2' }, null).coupon_code, undefined);
  });

  it('sends a line with no variant as variant 0', () => {
    const [line] = quoteRequest([{ ...items[0], product_variant_id: undefined }], form(), undefined, { zipCode: '1', phone: '2' }, null).items;
    assert.equal(line.product_variant_id, 0);
  });

  it('places the order for the total the customer saw, with the phone as typed (trimmed)', () => {
    const payload = placeOrderPayload(items, form({ phone: ' 98765 43210 ', zipCode: ' 400001 ' }), undefined, 55050, 'cash_on_delivery', null);
    assert.deepEqual(payload, {
      order: {
        expected_total: '550.50', payment_method: 'cash_on_delivery', coupon_code: undefined, address_id: undefined,
        shipping_address: {
          full_name: 'Asha Rao', email: 'asha@example.com', phone: '98765 43210', address: '12 MG Road', city: 'Mumbai',
          state: 'Maharashtra', zip_code: '400001', country: 'IN',
        },
      },
      items: [{ product_id: 7, product_variant_id: 70, quantity: 2 }],
    });
    assert.equal(placeOrderPayload(items, form(), 5, 100, 'online', 'SAVE10').order.coupon_code, 'SAVE10');
    assert.equal(placeOrderPayload(items, form(), 5, 100, 'online', null).order.address_id, 5);
  });

  it('saves a typed address with blank state and PIN left out, and as default only when it is the first', () => {
    assert.deepEqual(addressToSave(form({ state: ' ', zipCode: '' }), true), {
      full_name: 'Asha Rao', phone_number: '98765 43210', address_line_1: '12 MG Road', city: 'Mumbai', state: undefined,
      postal_code: undefined, country: 'IN', address_type: 'shipping', is_default: true,
    });
    assert.equal(addressToSave(form(), false).is_default, false);
    assert.equal(addressToSave(form(), false).postal_code, '400001');
  });
});

describe('Judging a price', () => {
  const quote = (overrides = {}) => ({ subtotal: '500.00', discount: '0.00', shipping_fee: '50.00', tax: '0.00', total: '550.00', serviceable: true, ...overrides });
  const summary = { subtotal: '500.00', total: '550.00' };

  it('accepts a price that matches the cart', () => {
    assert.deepEqual(judgeQuote(quote(), summary, '400001'), { accepted: true, priceChange: null });
  });

  it('refuses an address the store does not deliver to, with the server\'s reason or its own', () => {
    assert.deepEqual(judgeQuote(quote({ serviceable: false, error_message: 'Not here.' }), summary, '400001'), { accepted: false, reason: 'unserviceable', message: 'Not here.' });
    assert.equal(
      judgeQuote(quote({ serviceable: false }), summary, '999999').message,
      "Sorry, we don't deliver to PIN code 999999 yet. Please enter a different delivery address.",
    );
  });

  it('refuses a total below ₹1 for items that cost something, even when a discount covers them', () => {
    assert.deepEqual(judgeQuote(quote({ total: '0.00' }), summary, '1'), { accepted: false, reason: 'zero_total' });
    assert.deepEqual(judgeQuote(quote({ total: '0.00', discount: '500.00' }), summary, '1'), { accepted: false, reason: 'zero_total' });
    assert.deepEqual(judgeQuote(quote({ total: '0.99', discount: '499.01' }), summary, '1'), { accepted: false, reason: 'zero_total' });
    assert.equal(judgeQuote(quote({ total: '1.00', discount: '499.00' }), summary, '1').accepted, true);
    assert.equal(judgeQuote(quote({ subtotal: '0.00', total: '0.00' }), { subtotal: '0.00', total: '0.00' }, '1').accepted, true);
  });

  it('asks the customer to accept new item prices, but not a different delivery charge', () => {
    assert.deepEqual(judgeQuote(quote({ subtotal: '600.00', total: '650.00' }), summary, '1'), {
      accepted: true, priceChange: { oldTotalPaise: 55000, newTotalPaise: 65000, acknowledged: false },
    });
    assert.deepEqual(judgeQuote(quote({ shipping_fee: '90.00', total: '590.00' }), summary, '1'), { accepted: true, priceChange: null });
    assert.deepEqual(judgeQuote(quote({ subtotal: '600.00', total: '650.00' }), null, '1'), { accepted: true, priceChange: null }, 'nothing to compare with');
  });
});

describe('Telling the customer how the payment went', () => {
  const verified = (data, success = true) => ({ success, data });

  it('a verified payment is confirmed', () => {
    assert.deepEqual(paymentOutcome(verified({ requires_review: false })), {
      toast: { level: 'success', message: '🎉 Payment verified and order confirmed!' },
      confirmation: { paymentSuccess: true },
    });
  });

  it('a payment made twice says the extra one is refunded, even if it also needs review', () => {
    const outcome = paymentOutcome(verified({ duplicate_payment: true, processing: true, requires_review: true }));
    assert.deepEqual(outcome.confirmation, { paymentSuccess: true, duplicatePayment: true });
    assert.equal(outcome.toast.message, 'This order was already paid. Your extra payment will be refunded to you.');
    assert.equal(outcome.toast.level, 'info');
  });

  it('a payment the bank is still confirming is processing', () => {
    const outcome = paymentOutcome(verified({ processing: true, requires_review: true }));
    assert.deepEqual(outcome.confirmation, { paymentProcessing: true });
    assert.equal(outcome.toast.message, 'Payment received. We are confirming it with the bank. This usually takes a moment.');
  });

  it('a payment that needs review, or an answer that is not a success, goes to review', () => {
    for (const answer of [verified({ requires_review: true }), verified({ requires_review: false }, false), verified(undefined, false)]) {
      const outcome = paymentOutcome(answer);
      assert.deepEqual(outcome.confirmation, { paymentReview: true });
      assert.deepEqual(outcome.toast, { level: 'warning', message: 'Payment requires review. Please check your order status.' });
    }
  });

  it('only an order with money received, or cash on delivery, is confirmed', () => {
    for (const state of [{ paymentSuccess: true }, { paymentReview: true }, { cashOnDelivery: true }]) {
      assert.equal(isOrderConfirmed(state), true, JSON.stringify(state));
    }
    // A payment the bank is still confirming keeps the cart until the order is paid (the receipt
    // removes the items then).
    for (const state of [{}, { paymentProcessing: true }, { paymentDismissed: true }, { paymentVerifyError: true }, { paymentInitializationFailed: true }, { gatewayScriptLoadFailed: true }]) {
      assert.equal(isOrderConfirmed(state), false, JSON.stringify(state));
    }
  });
});

describe('The order summary lines', () => {
  it("are the server's priced lines once quoted, else the cart's", () => {
    assert.deepEqual(summaryLines(null, items), [{ key: 'cart-1', product_name: 'Tee', variant_name: 'M', quantity: 2, total: '500.00' }]);
    const quoted = { items: [{ product_name: 'Tee', variant_name: 'M', quantity: 2, total: '480.00' }] };
    assert.deepEqual(summaryLines(quoted, items), [{ key: 'quote-0', product_name: 'Tee', variant_name: 'M', quantity: 2, total: '480.00' }]);
    assert.deepEqual(summaryLines({}, items)[0].key, 'cart-1', 'a quote without lines falls back to the cart');
  });
});
