import { expect, test, type Page, type Route } from '@playwright/test';
import { COUPON, PRODUCT_PATH } from './constants';
import { amountRow, buyNow, fillShipping, openSignedIn, reviewOrder, shipping, signIn } from './checkout';
import {
  ABROAD, HOME, MOCK_ORDER, OFFICE, QUOTE, changeQuote, confirmationState, failRequest, mockGatewayOrder, mockOnlinePayment,
  mockPlacedOrder, mockQuote, mockSavedAddresses, recordNavigations, recordRequests,
} from './checkoutMocks';

// How the checkout page behaves, step by step: what it checks in the form, what it asks the API,
// what it does with each answer, and what it hands to the confirmation page. The API answers that a
// real run can't produce on demand (an unserviceable PIN, a payment that needs review) are
// replaced; everything else is the real storefront and API. checkout-online-payment and
// checkout-cash-on-delivery cover the real end-to-end orders.

const placeOrder = (page: Page) => page.getByRole('button', { name: 'Place Order' }).click();
const toast = (page: Page, message: string | RegExp) => expect(page.getByRole('alert').filter({ hasText: message }).first()).toBeVisible();

test.describe('the shipping form', () => {
  test('a field is checked as the customer leaves it, and cleared as they type', async ({ page }) => {
    await buyNow(page);
    const name = page.getByLabel('Full Name');
    await name.fill('A');
    await page.getByLabel('Email').click();
    await expect(page.getByText('Full Name must be at least 2 characters.')).toBeVisible();
    await name.fill('As');
    await expect(page.getByText('Full Name must be at least 2 characters.')).toBeHidden();

    await page.getByLabel('Email').fill('not-an-email');
    await page.getByLabel('Phone Number').click();
    await expect(page.getByText('Please provide a valid email address.')).toBeVisible();

    await page.getByRole('textbox', { name: 'Address' }).fill('ab');
    await page.getByLabel('PIN Code').click();
    await expect(page.getByText('Street address must be at least 3 characters.')).toBeVisible();
  });

  test('every problem is shown on submit, with the first one in a toast, and the page stays on the form', async ({ page }) => {
    await buyNow(page);
    await fillShipping(page, shipping({ fullName: 'A', phone: '123' }));
    await page.getByRole('button', { name: 'Review Order' }).click();

    await toast(page, 'Full Name must be at least 2 characters.');
    await expect(page.locator('p[role="alert"]', { hasText: 'Full Name must be at least 2 characters.' })).toBeVisible();
    await expect(page.locator('p[role="alert"]').filter({ hasText: /phone/i })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeHidden();
  });

  test('a PIN listed under another state than the one chosen shows a notice, on the form and on the review', async ({ page }) => {
    await buyNow(page);
    await fillShipping(page, shipping());
    await expect(page.locator('#shipping-state')).toHaveValue('Maharashtra');
    await expect(page.getByTestId('pin-state-notice')).toBeHidden();

    await page.locator('#shipping-state').selectOption('Karnataka');
    await expect(page.getByTestId('pin-state-notice')).toContainText('India Post lists PIN 400001 under Maharashtra, but you selected Karnataka.');

    await page.getByLabel('City / Locality').fill('Mumbai');
    await reviewOrder(page);
    await expect(page.getByTestId('pin-state-notice')).toContainText('you selected Karnataka');

    await page.getByRole('button', { name: 'Edit' }).click();
    await page.locator('#shipping-state').selectOption('Maharashtra');
    await expect(page.getByTestId('pin-state-notice')).toBeHidden();
  });

  test('the request for a price carries the address as typed, with the phone as digits', async ({ page }) => {
    const quotes = recordRequests(page, 'POST', '/orders/preview');
    await buyNow(page);
    await fillShipping(page, shipping({ phone: '98765 43210' }));
    await reviewOrder(page);

    expect(quotes).toHaveLength(1);
    expect(quotes[0]).toEqual({
      items: [{ product_id: expect.any(Number), product_variant_id: expect.any(Number), quantity: 1 }],
      shipping_address: {
        full_name: 'Asha Guest', email: 'asha.guest@example.com', phone: '9876543210', address: '12 MG Road',
        city: 'Mumbai', state: 'Maharashtra', zip_code: '400001', country: 'IN',
      },
    });
  });
});

test.describe('the price for the address', () => {
  test('an address the store does not deliver to stays on the form with the reason', async ({ page }) => {
    await changeQuote(page, (quote) => {
      quote.serviceable = false;
      quote.error_message = 'We do not deliver to this PIN yet.';
    });
    await buyNow(page);
    await fillShipping(page, shipping());
    await page.getByRole('button', { name: 'Review Order' }).click();

    await toast(page, 'We do not deliver to this PIN yet.');
    await expect(page.locator('p[role="alert"]', { hasText: 'We do not deliver to this PIN yet.' })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeHidden();
    await expect(page.getByText('Shipping (estimate)')).toBeVisible();
  });

  test('a price below ₹1 for items that cost something is refused', async ({ page }) => {
    await changeQuote(page, (quote) => {
      quote.total = '0.00';
    });
    await buyNow(page);
    await fillShipping(page, shipping());
    await page.getByRole('button', { name: 'Review Order' }).click();

    await toast(page, 'The order total must be at least ₹1.00. Please review your cart.');
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeHidden();
  });

  test('a changed item price must be accepted before the order can be placed', async ({ page }) => {
    await changeQuote(page, (quote, call) => {
      if (call > 1) return;
      quote.subtotal = '600.00';
      quote.total = '650.00';
    });
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);

    await expect(page.getByText('Notice: Item Pricing Has Changed')).toBeVisible();
    await expect(page.getByText(/previous estimated total was/)).toContainText('₹550');
    await expect(page.getByText(/authoritative store total is now/)).toContainText('₹650');
    await expect(page.getByRole('button', { name: 'Place Order' })).toBeDisabled();

    await page.getByRole('button', { name: /I understand and accept the updated total of/ }).click();
    await expect(page.getByText('has been reviewed and accepted')).toBeVisible();
    await expect(page.getByText('Notice: Item Pricing Has Changed')).toBeHidden();
    await expect(page.getByRole('button', { name: 'Place Order' })).toBeEnabled();

    // Going back to edit forgets it; the same prices again, and the page doesn't ask twice for nothing.
    await page.getByRole('button', { name: 'Edit' }).click();
    await page.getByRole('button', { name: 'Review Order' }).click();
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeVisible();
    await expect(page.getByText('Notice: Item Pricing Has Changed')).toBeHidden();
    await expect(page.getByText('has been reviewed and accepted')).toBeHidden();
  });

  test('a different delivery charge for the address is not a price change', async ({ page }) => {
    await changeQuote(page, (quote) => {
      quote.shipping_fee = '90.00';
      quote.total = '590.00';
    });
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);

    await expect(page.getByText('Notice: Item Pricing Has Changed')).toBeHidden();
    await expect(amountRow(page, 'Total')).toContainText('₹590.00');
    await expect(page.getByRole('button', { name: 'Place Order' })).toBeEnabled();
  });

  test('cash on delivery is offered only when the quote allows it, with the reason when it does not', async ({ page }) => {
    await changeQuote(page, (quote) => {
      quote.cash_on_delivery = { available: false, reason: 'Cash on delivery is not available for this PIN.' };
    });
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);

    await expect(page.getByRole('radio', { name: /Pay online/ })).toBeChecked();
    await expect(page.getByRole('radio', { name: /Cash on delivery/ })).toBeDisabled();
    await expect(page.getByText('Cash on delivery is not available for this PIN.')).toBeVisible();
  });

  test('a guest is pointed to sign in for a coupon', async ({ page }) => {
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);

    await expect(page.getByText('Have a coupon?')).toBeVisible();
    await expect(page.getByRole('link', { name: 'Sign in' })).toHaveAttribute('href', '/login');
  });
});

test.describe('placing the order', () => {
  test('the order sent is what the customer saw and typed, with the guest token kept for this tab only', async ({ page }) => {
    const orders = recordRequests(page, 'POST', '/orders');
    await mockPlacedOrder(page, { payment_method: 'cash_on_delivery' });
    await recordNavigations(page);
    await buyNow(page);
    await fillShipping(page, shipping({ phone: '98765 43210' }));
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();
    await placeOrder(page);

    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    expect(orders).toEqual([{
      order: {
        expected_total: '550.00',
        payment_method: 'cash_on_delivery',
        shipping_address: {
          full_name: 'Asha Guest', email: 'asha.guest@example.com', phone: '9876543210', address: '12 MG Road',
          city: 'Mumbai', state: 'Maharashtra', zip_code: '400001', country: 'IN',
        },
      },
      items: [{ product_id: expect.any(Number), product_variant_id: expect.any(Number), quantity: 1 }],
    }]);
    expect(await page.evaluate(() => sessionStorage.getItem('guest_order_token_ORD-MOCK-1'))).toBe('guest-token-1');
    expect(await page.evaluate(() => localStorage.getItem('guest_order_token_ORD-MOCK-1'))).toBeNull();
  });

  // What happens after the order exists, by how the payment went. `state` is what the confirmation
  // page is handed; `cartEmptied` whether the purchased items left the cart (only when money was received).
  type Outcome = { name: string; arrange: (page: Page) => Promise<void>; toast: string | RegExp; state: Record<string, boolean>; cartEmptied: boolean };
  const online = (verify: Record<string, unknown>) => (page: Page) => mockOnlinePayment(page, verify);
  const outcomes: Outcome[] = [
    { name: 'a verified payment', arrange: online({}), toast: /Payment verified and order confirmed!/, state: { paymentSuccess: true }, cartEmptied: true },
    { name: 'a payment made twice', arrange: online({ duplicate_payment: true }), toast: 'This order was already paid. Your extra payment will be refunded to you.', state: { paymentSuccess: true, duplicatePayment: true }, cartEmptied: true },
    // Not yet paid: the cart is kept until the receipt sees the order paid.
    { name: 'a payment the bank is still confirming', arrange: online({ processing: true }), toast: 'Payment received. We are confirming it with the bank. This usually takes a moment.', state: { paymentProcessing: true }, cartEmptied: false },
    { name: 'a payment that needs review', arrange: online({ requires_review: true }), toast: 'Payment requires review. Please check your order status.', state: { paymentReview: true }, cartEmptied: true },
    {
      name: 'a verification that fails',
      arrange: async (page) => {
        await mockOnlinePayment(page);
        await failRequest(page, '/payments/verify', 500, 'Verification is down');
      },
      toast: "We couldn't confirm your payment yet. If you were charged, don't pay again: your order updates once the bank confirms it.",
      state: { paymentVerifyError: true },
      cartEmptied: false,
    },
    {
      name: 'a closed payment window',
      arrange: (page) => mockOnlinePayment(page, {}, 'dismiss'),
      toast: 'Payment window was dismissed. You can complete payment on your receipt.',
      state: { paymentDismissed: true },
      cartEmptied: false,
    },
    {
      name: 'a gateway that does not start',
      arrange: async (page) => {
        await mockPlacedOrder(page);
        await page.route('**/api/v1/payments/create_order', (route) => route.fulfill({ json: { success: false } }));
      },
      toast: 'Order created, but payment gateway could not be initialized. You can complete payment on your receipt.',
      state: { paymentInitializationFailed: true },
      cartEmptied: false,
    },
    {
      name: 'a gateway script that does not load',
      arrange: async (page) => {
        await mockPlacedOrder(page);
        await mockGatewayOrder(page);
        await page.route('https://checkout.razorpay.com/v1/checkout.js', (route) => route.abort());
      },
      toast: 'Order created, but payment gateway script could not load. You can complete payment on your receipt.',
      state: { gatewayScriptLoadFailed: true },
      cartEmptied: false,
    },
  ];

  for (const outcome of outcomes) {
    test(`${outcome.name} goes to the confirmation page ${outcome.cartEmptied ? 'and empties the cart' : 'and keeps the cart'}`, async ({ page }) => {
      await recordNavigations(page);
      await outcome.arrange(page);
      await buyNow(page);
      await fillShipping(page, shipping());
      await reviewOrder(page);
      await placeOrder(page);

      await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
      await toast(page, outcome.toast);
      expect(await confirmationState(page)).toEqual({
        url: '/order-confirmation/ORD-MOCK-1',
        state: { orderId: MOCK_ORDER.id, orderNumber: MOCK_ORDER.order_number, guestToken: MOCK_ORDER.guest_token, ...outcome.state },
      });
      // The guest cart is the one list under its own key (the keys beside it hold other records).
      const lines = await page.evaluate(() =>
        Object.entries(localStorage)
          .filter(([key]) => /^carty-guest-cart:[^:]+$/.test(key))
          .flatMap(([, value]) => JSON.parse(value) as unknown[]).length);
      expect(lines === 0).toBe(outcome.cartEmptied);
    });
  }

  test('cash on delivery is confirmed when placed and empties the cart', async ({ page }) => {
    await recordNavigations(page);
    await mockPlacedOrder(page, { payment_method: 'cash_on_delivery' });
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();
    await placeOrder(page);

    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    await toast(page, 'Order confirmed! Pay in cash when it arrives.');
    expect((await confirmationState(page)).state).toEqual({ orderId: 9001, orderNumber: 'ORD-MOCK-1', guestToken: 'guest-token-1', cashOnDelivery: true });
  });

  test('an order the server refuses stays on the review with the reason, ready to try again', async ({ page }) => {
    await failRequest(page, '/orders', 422, 'The total changed. Please review your order.', 'POST');
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);
    await placeOrder(page);

    await toast(page, 'The total changed. Please review your order.');
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Place Order' })).toBeEnabled();
  });

  // The order exists by then: placing it again would make a second one, so the customer goes to
  // its receipt to pay.
  test('a failure while starting the payment is reported, and the customer goes to the receipt to pay', async ({ page }) => {
    await recordNavigations(page);
    await mockPlacedOrder(page);
    await failRequest(page, '/payments/create_order', 502, 'The payment gateway is unreachable.');
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);
    await placeOrder(page);

    await toast(page, 'The payment gateway is unreachable. You can complete payment on your receipt.');
    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    expect((await confirmationState(page)).state).toMatchObject({ paymentInitializationFailed: true });
  });

  test('the payment window opens with the store, the order and the customer filled in', async ({ page }) => {
    await mockPlacedOrder(page);
    await mockGatewayOrder(page);
    await page.route('https://checkout.razorpay.com/v1/checkout.js', (route) =>
      route.fulfill({
        contentType: 'application/javascript',
        body: `window.Razorpay = function (options) { window.__razorpayOptions = options; this.open = function () {}; };`,
      }),
    );
    await buyNow(page);
    await fillShipping(page, shipping());
    await reviewOrder(page);
    await placeOrder(page);

    await expect.poll(() => page.evaluate(() => (window as unknown as { __razorpayOptions?: unknown }).__razorpayOptions)).toMatchObject({
      key: 'rzp_test_e2e',
      amount: 55000,
      currency: 'INR',
      description: 'Order #ORD-MOCK-1',
      order_id: 'order_MOCK1',
      prefill: { name: 'Asha Guest', email: 'asha.guest@example.com', contact: '9876543210' },
    });
    // The window is open and the order not yet confirmed: the page stays, with the button free again.
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Place Order' })).toBeEnabled();
  });
});

// A signed-in customer: saved addresses, coupons, and a cart held by the API.
test.describe('a signed-in customer', () => {
  test.beforeEach(async ({ page }) => {
    await signIn(page);
    await mockSavedAddresses(page, [HOME, OFFICE, ABROAD]);
  });

  test.afterEach(async ({ page }) => {
    // Buy Now added the tee to the customer's real cart; leave it empty for the specs that follow.
    // The API accepts a cookie-authenticated change only from the store's own page.
    const own = { Origin: new URL(page.url()).origin, 'X-Requested-With': 'XMLHttpRequest' };
    const cart = await page.request.get('/api/v1/cart');
    expect(cart.ok()).toBe(true);
    for (const item of (await cart.json()).data.items) {
      expect((await page.request.delete(`/api/v1/cart/remove?item_id=${item.id}`, { headers: own })).ok()).toBe(true);
    }
  });

  test('the default saved address is chosen, and the form stays hidden', async ({ page }) => {
    const quotes = recordRequests(page, 'POST', '/orders/preview');
    await mockQuote(page);
    await buyNow(page, { signedIn: true });

    await expect(page.getByText('Saved Delivery Addresses')).toBeVisible();
    await expect(page.getByText('Asha Home')).toBeVisible();
    await expect(page.getByText('Default')).toBeVisible();
    await expect(page.getByText('Shipping not available to US')).toBeVisible();
    await expect(page.getByLabel('Full Name')).toBeHidden();

    await reviewOrder(page);
    await expect(page.getByText('12 MG Road, Flat 4')).toBeVisible();
    await expect(page.getByText('Mumbai, Maharashtra 400001')).toBeVisible();
    expect(quotes).toEqual([{
      address_id: 11,
      items: [{ product_id: expect.any(Number), product_variant_id: expect.any(Number), quantity: 1 }],
      shipping_address: {
        full_name: 'Asha Home', email: 'e2e.customer@example.com', phone: '9876543210', address: '12 MG Road, Flat 4',
        city: 'Mumbai', state: 'Maharashtra', zip_code: '400001', country: 'IN',
      },
    }]);
  });

  test('another saved address can be chosen, and a new one typed, then the saved list comes back', async ({ page }) => {
    const quotes = recordRequests(page, 'POST', '/orders/preview');
    await mockQuote(page);
    await buyNow(page, { signedIn: true });

    await page.getByText('Asha Office').click();
    await reviewOrder(page);
    await expect(page.getByText('Bengaluru, Karnataka 560001')).toBeVisible();
    expect(quotes[0]).toMatchObject({ address_id: 12, shipping_address: { full_name: 'Asha Office', city: 'Bengaluru', zip_code: '560001' } });

    await page.getByRole('button', { name: 'Edit' }).click();
    await page.getByRole('button', { name: 'Enter a new address' }).click();
    await expect(page.getByLabel('Full Name')).toHaveValue('E2E Customer');
    await expect(page.getByLabel('Email')).toHaveValue('e2e.customer@example.com');
    await expect(page.getByRole('textbox', { name: 'Address' })).toHaveValue('');
    await expect(page.getByLabel('PIN Code')).toHaveValue('');

    await page.getByRole('button', { name: 'Use a saved address' }).click();
    await expect(page.getByLabel('Full Name')).toBeHidden();
    await reviewOrder(page);
    await expect(page.getByText('Mumbai, Maharashtra 400001')).toBeVisible();
    expect(quotes.at(-1)).toMatchObject({ address_id: 11 });
  });

  test('a saved address is placed by its id, and nothing new is saved', async ({ page }) => {
    const orders = recordRequests(page, 'POST', '/orders');
    const created = recordRequests(page, 'POST', '/addresses');
    await mockQuote(page);
    await mockPlacedOrder(page, { payment_method: 'cash_on_delivery' });
    await buyNow(page, { signedIn: true });
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();
    await placeOrder(page);

    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    expect(orders[0]).toMatchObject({ order: { address_id: 11, payment_method: 'cash_on_delivery', expected_total: '550.00' } });
    expect(created).toEqual([]);
  });

  test('a new address is saved to the account after the order, unless the customer unticks it', async ({ page }) => {
    const created = recordRequests(page, 'POST', '/addresses');
    await page.route('**/api/v1/addresses', (route) =>
      route.request().method() === 'POST' ? route.fulfill({ json: { success: true, data: { ...HOME, id: 99 } } }) : route.fallback());
    await mockQuote(page);
    await mockPlacedOrder(page, { payment_method: 'cash_on_delivery' });
    await buyNow(page, { signedIn: true });
    await page.getByRole('button', { name: 'Enter a new address' }).click();
    await fillShipping(page, shipping({ fullName: 'Asha New', phone: '9000000001', address: '5 Park Street' }));
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();
    await placeOrder(page);

    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    await expect.poll(() => created.length).toBe(1);
    expect(created[0]).toEqual({
      address: {
        full_name: 'Asha New', phone_number: '9000000001', address_line_1: '5 Park Street', city: 'Mumbai', state: 'Maharashtra',
        postal_code: '400001', country: 'IN', address_type: 'shipping', is_default: false,
      },
    });
  });

  test('an address typed with the box unticked is not saved', async ({ page }) => {
    const created = recordRequests(page, 'POST', '/addresses');
    await mockQuote(page);
    await mockPlacedOrder(page, { payment_method: 'cash_on_delivery' });
    await buyNow(page, { signedIn: true });
    await page.getByRole('button', { name: 'Enter a new address' }).click();
    await fillShipping(page, shipping({ fullName: 'Asha New' }));
    await page.getByLabel('Save this address to my account').uncheck();
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();
    await placeOrder(page);

    await expect(page).toHaveURL(/\/order-confirmation\/ORD-MOCK-1/);
    expect(created).toEqual([]);
  });

  test('a coupon is priced by the server, can take cash on delivery away, and is removed with its reason when it stops working', async ({ page }) => {
    const quotes = recordRequests(page, 'POST', '/orders/preview');
    let couponStatus: 'ok' | 'invalid' | 'expired' = 'ok';
    await page.route('**/api/v1/orders/preview', (route) => {
      const sent = route.request().postDataJSON() as { coupon_code?: string };
      if (sent.coupon_code && couponStatus === 'invalid') return route.fulfill({ status: 422, json: { success: false, error: 'Coupon is not valid.' } });
      if (sent.coupon_code && couponStatus === 'expired') return route.fulfill({ status: 422, json: { success: false, error: 'Coupon has expired' } });
      const discounted = sent.coupon_code
        ? { ...QUOTE, discount: '100.00', total: '450.00', cash_on_delivery: { available: false, reason: 'Not available with a coupon.' } }
        : QUOTE;
      return route.fulfill({ json: { success: true, data: discounted } });
    });
    await buyNow(page, { signedIn: true });
    await reviewOrder(page);
    await page.getByRole('radio', { name: /Cash on delivery/ }).check();

    // An invalid code says why and applies nothing.
    couponStatus = 'invalid';
    await page.getByLabel('Coupon code').fill(COUPON.toLowerCase());
    await page.getByRole('button', { name: 'Apply' }).click();
    await expect(page.locator('p[role="alert"]', { hasText: 'Coupon is not valid.' })).toBeVisible();
    await expect(amountRow(page, 'Total')).toContainText('₹550.00');

    // A valid code (sent in capitals) lowers the total, and here cash on delivery no longer applies.
    couponStatus = 'ok';
    await page.getByRole('button', { name: 'Apply' }).click();
    await expect(page.getByText(`Coupon ${COUPON} applied`)).toBeVisible();
    expect(quotes.at(-1)).toMatchObject({ coupon_code: COUPON });
    await expect(amountRow(page, 'Total')).toContainText('₹450.00');
    await expect(page.getByText(`Discount (${COUPON})`)).toBeVisible();
    await expect(page.getByRole('radio', { name: /Pay online/ })).toBeChecked();
    await expect(page.getByRole('radio', { name: /Cash on delivery/ })).toBeDisabled();

    // Removing it prices the order again without it.
    await page.getByRole('button', { name: 'Remove' }).click();
    await expect(page.getByLabel('Coupon code')).toBeVisible();
    await expect(amountRow(page, 'Total')).toContainText('₹550.00');
    expect(quotes.at(-1)).not.toHaveProperty('coupon_code');

    // Applied again, then the code expires before the customer continues from the form.
    await page.getByLabel('Coupon code').fill(COUPON);
    await page.getByRole('button', { name: 'Apply' }).click();
    await expect(page.getByText(`Coupon ${COUPON} applied`)).toBeVisible();
    await page.getByRole('button', { name: 'Edit' }).click();
    couponStatus = 'expired';
    await page.getByRole('button', { name: 'Review Order' }).click();

    await toast(page, `Coupon ${COUPON} was removed: Coupon has expired. Continue again to see the new total.`);
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeHidden();
    couponStatus = 'ok';
    await page.getByRole('button', { name: 'Review Order' }).click();
    await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeVisible();
    await expect(page.getByLabel('Coupon code')).toBeVisible();
    await expect(amountRow(page, 'Total')).toContainText('₹550.00');
  });

  test('an item that is no longer available sends the customer back to the cart', async ({ page }) => {
    // The cart as GET /cart and POST /cart/add (Buy Now) answer with it, with an item flagged unavailable.
    const flagUnavailable = async (route: Route) => {
      const response = await route.fetch();
      const body = await response.json();
      body.data = { ...body.data, has_unavailable_items: true };
      await route.fulfill({ response, json: body });
    };
    await page.route('**/api/v1/cart', flagUnavailable);
    await page.route('**/api/v1/cart/add', flagUnavailable);
    await openSignedIn(page, PRODUCT_PATH);
    await page.getByRole('button', { name: 'Buy Now' }).click();

    await expect(page).toHaveURL(/\/cart$/);
    await toast(page, 'One or more items in your cart are no longer available. Please review your cart.');
  });
});
