import { expect, test, type Page } from '@playwright/test';
import { openSignedIn, signIn } from './checkout';
import { orderCard } from './orders';
import { stubRazorpayCheckout } from './razorpayStub';
import { FUTURE, PAST, address, items, mockAddresses, mockCancel, mockOrders, order } from './accountMocks';

// The customer's account page: the profile, orders, wishlist and saved addresses. Orders and
// addresses are answered by accountMocks, so every state the page can be in is exact; the specs that
// save something answer the save themselves, so the seeded customer stays as found.
// Nothing is saved for real.

const tab = (page: Page, name: string) => page.getByRole('button', { name, exact: true });

async function openAccount(page: Page, path = '/profile') {
  await signIn(page);
  await openSignedIn(page, path);
}

// The cancel question's own button, inside the question's dialog.
const confirmCancel = (page: Page) =>
  page.getByRole('dialog', { name: 'Cancel Order' }).getByRole('button', { name: 'Cancel Order' });

const tabParam = (page: Page) => new URL(page.url()).searchParams.get('tab');

test('the tab is named in the address, and an unknown one shows the profile', async ({ page }) => {
  await mockOrders(page, []);
  await mockAddresses(page, []);
  await openAccount(page, '/profile?tab=bogus');
  await expect(page.getByRole('heading', { name: 'Personal Information' })).toBeVisible();
  await expect.poll(() => tabParam(page)).toBe('profile');

  await tab(page, 'Orders').click();
  await expect(page.getByText('No orders yet')).toBeVisible();
  await expect.poll(() => tabParam(page)).toBe('orders');

  await tab(page, 'Addresses').click();
  await expect(page.getByRole('heading', { name: 'Saved Addresses', exact: true })).toBeVisible();
  await expect.poll(() => tabParam(page)).toBe('addresses');
});

test('the profile shows the account, and a name can be changed', async ({ page }) => {
  await openAccount(page);
  await expect(page.getByText('e2e.customer@example.com').first()).toBeVisible();

  const saves: unknown[] = [];
  await page.route(
    (url) => /^\/api\/v1\/users\/\d+$/.test(url.pathname),
    (route) => {
      if (route.request().method() !== 'PATCH') return route.fallback();
      const body = route.request().postDataJSON();
      saves.push(body);
      return route.fulfill({ json: { success: true, data: { name: body.user.name, email_address: 'e2e.customer@example.com' } } });
    },
  );

  // A name is needed; nothing is sent without one.
  await page.getByRole('button', { name: 'Edit profile' }).click();
  await expect(page.getByText('(Read-only)')).toBeVisible();
  const name = page.getByPlaceholder('Enter your full name');
  await name.fill('   ');
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Name is required')).toBeVisible();
  expect(saves).toHaveLength(0);

  // Typing clears the message; Cancel puts the saved name back.
  await name.pressSequentially('Temp');
  await expect(page.getByText('Name is required')).toBeHidden();
  await page.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(page.getByPlaceholder('Enter your full name')).toBeHidden();
  await page.getByRole('button', { name: 'Edit profile' }).click();
  await expect(page.getByPlaceholder('Enter your full name')).not.toHaveValue(/Temp/);

  // The name is sent without its spaces, and the page shows the answer.
  await page.getByPlaceholder('Enter your full name').fill('  Asha Rao  ');
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Profile updated successfully')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Edit profile' })).toBeVisible();
  await expect(page.getByText('Asha Rao', { exact: true })).toBeVisible();
  expect(saves).toEqual([{ user: { name: 'Asha Rao' } }]);
});

test('a name the store refuses is reported and stays in the box', async ({ page }) => {
  await openAccount(page);
  await page.route(
    (url) => /^\/api\/v1\/users\/\d+$/.test(url.pathname),
    (route) => (route.request().method() === 'PATCH' ? route.fulfill({ status: 422, json: { success: false, message: 'Name is too long' } }) : route.fallback()),
  );

  await page.getByRole('button', { name: 'Edit profile' }).click();
  await page.getByPlaceholder('Enter your full name').fill('Someone Else');
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Name is too long')).toBeVisible();
  await expect(page.getByPlaceholder('Enter your full name')).toHaveValue('Someone Else');
  await expect(page.getByRole('button', { name: 'Save changes' })).toBeEnabled();
});

test('leaving a tab keeps what was open on it', async ({ page }) => {
  await mockOrders(page, [order()]);
  await mockAddresses(page, []);
  await openAccount(page);

  await page.getByRole('button', { name: 'Edit profile' }).click();
  await page.getByPlaceholder('Enter your full name').fill('Half typed');
  await tab(page, 'Orders').click();
  await orderCard(page, 'ORD-E2E-0001').getByRole('button', { name: 'View structured items' }).click();
  await expect(page.getByText('Ordered Items')).toBeVisible();

  await tab(page, 'Profile').click();
  await expect(page.getByPlaceholder('Enter your full name')).toHaveValue('Half typed');

  await tab(page, 'Orders').click();
  await expect(page.getByText('Ordered Items')).toBeVisible();
});

test('which actions an order offers depends on its state', async ({ page }) => {
  const confirmedCod = { payment_method: 'cash_on_delivery', payment_status: 'unpaid', amount_due_on_delivery: '550.00' };
  await mockOrders(page, [
    order({ id: 1, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', expires_at: FUTURE }),
    order({ id: 2, order_number: 'ORD-E2E-B', status: 'pending', payment_status: 'unpaid', is_expired: true }),
    order({ id: 3, order_number: 'ORD-E2E-C', status: 'pending', payment_status: 'unpaid', expires_at: PAST }),
    order({ id: 4, order_number: 'ORD-E2E-D', status: 'pending', payment_status: 'paid' }),
    order({ id: 5, order_number: 'ORD-E2E-E', status: 'confirmed', ...confirmedCod }),
    order({ id: 6, order_number: 'ORD-E2E-F', status: 'processing', ...confirmedCod }),
    order({ id: 7, order_number: 'ORD-E2E-G', status: 'shipped', ...confirmedCod }),
    order({ id: 8, order_number: 'ORD-E2E-H', status: 'processing' }),
    order({ id: 9, order_number: 'ORD-E2E-I', return_options: { eligible: true, deadline: FUTURE, items: [] } }),
    order({ id: 10, order_number: 'ORD-E2E-J', return_options: { eligible: false, deadline: PAST, items: [] } }),
    order({ id: 11, order_number: 'ORD-E2E-K', return_options: { eligible: false, deadline: FUTURE, items: [] } }),
    order({ id: 12, order_number: 'ORD-E2E-L' }),
    order({ id: 13, order_number: 'ORD-E2E-M', status: 'return_requested' }),
    order({ id: 14, order_number: 'ORD-E2E-N', status: 'payment_requires_review' }),
  ]);
  await openAccount(page, '/profile?tab=orders');
  await expect(page.getByText('Order #ORD-E2E-A')).toBeVisible();

  const has = async (number: string, action: string, shown: boolean) => {
    const card = orderCard(page, `ORD-E2E-${number}`);
    await expect(card.getByRole('button', { name: action, exact: true }), `${number}: ${action}`).toHaveCount(shown ? 1 : 0);
  };
  const expired = (number: string, shown: boolean) =>
    expect(orderCard(page, `ORD-E2E-${number}`).getByText('Expired', { exact: true }), `${number}: Expired`).toHaveCount(shown ? 1 : 0);

  // An unpaid online order can be paid until it expires, either as the API says or by its date.
  await has('A', 'Complete Payment Now', true);
  await has('A', 'Cancel Order', true);
  await expired('A', false);
  for (const number of ['B', 'C']) {
    await has(number, 'Complete Payment Now', false);
    await has(number, 'Cancel Order', false);
    await expired(number, true);
  }
  // A pending order that is already paid is only cancellable.
  await has('D', 'Complete Payment Now', false);
  await has('D', 'Cancel Order', true);

  // Any confirmed order can be cancelled until it ships (a paid one is refunded); one under payment review can't.
  await has('E', 'Cancel Order', true);
  await has('F', 'Cancel Order', true);
  await has('G', 'Cancel Order', false);
  await has('H', 'Cancel Order', true);
  await has('N', 'Cancel Order', false);
  await expect(orderCard(page, 'ORD-E2E-E').getByText('Cash on delivery: pay ₹550 when it arrives')).toBeVisible();
  await expect(orderCard(page, 'ORD-E2E-A').getByText('Cash on delivery')).toHaveCount(0);

  // A delivered order can be bought again, and returned while the window is open.
  await has('I', 'Buy again', true);
  await has('I', 'Request return', true);
  await has('A', 'Buy again', false);
  await has('H', 'Request return', false);
  await expect(orderCard(page, 'ORD-E2E-I').getByText(/Returns closed/)).toHaveCount(0);
  await expect(orderCard(page, 'ORD-E2E-J').getByText('Returns closed 15 Jan')).toBeVisible();
  await has('J', 'Request return', false);
  for (const number of ['K', 'L']) await expect(orderCard(page, `ORD-E2E-${number}`).getByText(/Returns closed/)).toHaveCount(0);

  // Statuses read as words.
  await expect(orderCard(page, 'ORD-E2E-M').getByText('Return requested', { exact: true })).toBeVisible();
  await expect(orderCard(page, 'ORD-E2E-N').getByText('Payment requires review', { exact: true })).toBeVisible();
  await expect(orderCard(page, 'ORD-E2E-A').getByText('Pending', { exact: true })).toBeVisible();
});

test('an order opens to its address, items and amounts', async ({ page }) => {
  await mockOrders(page, [
    order({
      id: 1,
      order_number: 'ORD-E2E-A',
      order_items: items(3),
      subtotal: '2700.00',
      shipping_fee: '60.00',
      discount: '100.00',
      coupon_code: 'SAVE100',
      tax: '457.63',
      total: '2660.00',
      created_at: '2020-03-04T10:00:00.000Z',
    }),
    order({ id: 2, order_number: 'ORD-E2E-B', order_items: items(2), pricing_details: { tax_inclusive: true }, tax: '137.29', total: '900.00' }),
    order({ id: 3, order_number: 'ORD-E2E-C', shipping_address: undefined }),
  ]);
  await openAccount(page, '/profile?tab=orders');

  // Closed, a card names its first item and how many more there are.
  const a = orderCard(page, 'ORD-E2E-A');
  await expect(a.getByText('Item 1 +2 more items')).toBeVisible();
  await expect(a.getByText(/Total:\s*₹2,660/).first()).toBeVisible();
  await expect(a.getByText('4 March 2020')).toBeVisible();
  await expect(orderCard(page, 'ORD-E2E-B').getByText('Item 1 +1 more item', { exact: true })).toBeVisible();
  await expect(a.getByText('Delivery Address')).toHaveCount(0);

  await a.getByRole('button', { name: 'View structured items' }).click();
  await expect(a.getByRole('button', { name: 'Hide items' })).toBeVisible();
  await expect(a.getByText('Delivery Address')).toBeVisible();
  await expect(a.getByText('📞 9876543210')).toBeVisible();
  await expect(a.getByText('Mumbai, Maharashtra - 400001')).toBeVisible();
  await expect(a.getByText('Variant: M / Blue').first()).toBeVisible();
  await expect(a.getByText(/Qty: 1 · Rate: ₹900/).first()).toBeVisible();
  await expect(a.getByText('Shipping Fee')).toBeVisible();
  await expect(a.getByText('Discount (SAVE100)')).toBeVisible();
  await expect(a.getByText('GST', { exact: true })).toBeVisible();
  await expect(a.getByText(/Includes .* GST/)).toHaveCount(0);

  // GST already in the prices is a note under the total, not a line added to it.
  const b = orderCard(page, 'ORD-E2E-B');
  await b.getByRole('button', { name: 'View structured items' }).click();
  await expect(b.getByText('GST', { exact: true })).toHaveCount(0);
  await expect(b.getByText(/Includes .*137.29 GST/)).toBeVisible();
  await expect(b.getByText('Shipping Fee')).toHaveCount(0);
  await expect(b.getByText(/^Discount/)).toHaveCount(0);

  // An order with no address still opens.
  const c = orderCard(page, 'ORD-E2E-C');
  await c.getByRole('button', { name: 'View structured items' }).click();
  await expect(c.getByText('Ordered Items')).toBeVisible();
  await expect(c.getByText('Delivery Address')).toHaveCount(0);

  await a.getByRole('button', { name: 'Hide items' }).click();
  await expect(a.getByText('Delivery Address')).toHaveCount(0);
});

test('with no orders the page offers the shop; a failed load is reported', async ({ page }) => {
  await mockOrders(page, []);
  await openAccount(page, '/profile?tab=orders');
  await expect(page.getByText('No orders yet')).toBeVisible();
  await page.getByRole('button', { name: 'Start Shopping' }).click();
  await expect(page).toHaveURL(/\/products/);

  // A route added later is asked first.
  await page.route((url) => url.pathname === '/api/v1/orders', (route) => route.fulfill({ status: 500, json: { success: false, message: 'down' } }));
  await page.goto('/profile?tab=orders');
  await expect(page.getByText('Failed to load orders').first()).toBeVisible();
});

test('cancelling an order asks first, then cancels it', async ({ page }) => {
  const orders = await mockOrders(page, [order({ id: 7, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', expires_at: FUTURE })]);
  const cancelled = await mockCancel(page, orders);
  await openAccount(page, '/profile?tab=orders');

  // Keep Order closes the question and cancels nothing.
  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' }).click();
  await expect(page.getByText('Are you sure you want to cancel this order?')).toBeVisible();
  await page.getByRole('button', { name: 'Keep Order' }).click();
  await expect(page.getByText('Are you sure you want to cancel this order?')).toBeHidden();
  expect(cancelled).toEqual([]);

  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' }).click();
  const loadsBefore = orders.loads;
  await confirmCancel(page).click();
  await expect(page.getByText('Order cancelled successfully')).toBeVisible();
  await expect(page.getByText('Are you sure you want to cancel this order?')).toBeHidden();
  expect(cancelled).toEqual([7]);
  await expect(orderCard(page, 'ORD-E2E-A').getByText('Cancelled', { exact: true })).toBeVisible();
  expect(orders.loads).toBeGreaterThan(loadsBefore);
  await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' })).toHaveCount(0);
});

test('cancelling a paid online order says it will be refunded', async ({ page }) => {
  await mockOrders(page, [order({ id: 8, order_number: 'ORD-E2E-H', status: 'processing', total: '1050.00' })]);
  await openAccount(page, '/profile?tab=orders');

  await orderCard(page, 'ORD-E2E-H').getByRole('button', { name: 'Cancel Order' }).click();

  await expect(page.getByText('The ₹1,050 you paid will be refunded to your original payment method', { exact: false })).toBeVisible();
});

test('an order the store will not cancel is reported and the question closes', async ({ page }) => {
  const orders = await mockOrders(page, [order({ id: 7, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', expires_at: FUTURE })]);
  await mockCancel(page, orders, { success: false });
  await openAccount(page, '/profile?tab=orders');

  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' }).click();
  await confirmCancel(page).click();
  await expect(page.getByText('Failed to cancel order')).toBeVisible();
  await expect(page.getByText('Are you sure you want to cancel this order?')).toBeHidden();
  await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' })).toBeVisible();
});

test('a cancellation that fails is reported, the question closes, and cancelling can be tried again', async ({ page }) => {
  const orders = await mockOrders(page, [order({ id: 7, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', expires_at: FUTURE })]);
  let attempts = 0;
  await page.route('**/api/v1/orders/*/cancel', (route) => {
    attempts += 1;
    return route.fulfill({ status: 422, json: { success: false, message: 'It has already shipped' } });
  });
  await openAccount(page, '/profile?tab=orders');

  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' }).click();
  await confirmCancel(page).click();
  await expect(page.getByText('It has already shipped')).toBeVisible();
  await expect(page.getByText('Are you sure you want to cancel this order?')).toBeHidden();

  // Asking again works: the question is not left holding the order it failed on.
  await mockCancel(page, orders);
  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' }).click();
  await confirmCancel(page).click();
  await expect(page.getByText('Order cancelled successfully')).toBeVisible();
  expect(attempts).toBe(1);
});

test('Buy again reports what went into the cart', async ({ page }) => {
  await mockOrders(page, [order({ id: 4, order_number: 'ORD-E2E-A' })]);
  const asked: unknown[] = [];
  let reply: unknown = {};
  await page.route('**/api/v1/cart/reorder', (route) => {
    asked.push(route.request().postDataJSON());
    return typeof reply === 'number'
      ? route.fulfill({ status: reply, json: { success: false, message: 'Cart is busy' } })
      : route.fulfill({ json: { success: true, data: { cart: {}, ...(reply as object) } } });
  });
  await openAccount(page, '/profile?tab=orders');
  const buyAgain = () => orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Buy again' }).click();
  const line = { product_name: 'Linen Shirt', variant_name: 'M', quantity: 1 };

  // Nothing could be added: the customer stays here and is told why.
  reply = { added: [], skipped: [{ ...line, reason: 'Out of stock' }, { product_name: 'Scarf', variant_name: null, reason: 'No longer sold' }] };
  await buyAgain();
  await expect(page.getByText('Nothing could be added: Linen Shirt (Out of stock); Scarf (No longer sold)')).toBeVisible();
  await expect(page).toHaveURL(/\/profile/);

  reply = { added: [], skipped: [] };
  await buyAgain();
  await expect(page.getByText('Nothing could be added.', { exact: true })).toBeVisible();

  reply = 503;
  await buyAgain();
  await expect(page.getByText('Cart is busy')).toBeVisible();
  await expect(page).toHaveURL(/\/profile/);
  await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Buy again' })).toBeEnabled();
  expect(asked).toEqual([{ order_id: 4 }, { order_id: 4 }, { order_id: 4 }]);

  // Part of it went in: the customer is told what did not, and lands in the cart.
  reply = { added: [line], skipped: [{ ...line, reason: 'Out of stock' }] };
  await buyAgain();
  await expect(page).toHaveURL(/\/cart$/);
  await expect(page.getByText('Added what we could. Linen Shirt (M): Out of stock')).toBeVisible();

  await page.goBack();
  reply = { added: [line], skipped: [] };
  await buyAgain();
  await expect(page).toHaveURL(/\/cart$/);
  await expect(page.getByText('Added to your cart')).toBeVisible();
});

test.describe('completing the payment of a pending order', () => {
  const pending = () => order({ id: 9, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', payment_method: 'online', expires_at: FUTURE });
  const created = { success: true, data: { razorpay_order_id: 'order_e2e1', amount: 90000, currency: 'INR', key_id: 'rzp_test_e2e', order_id: 9, order_number: 'ORD-E2E-A', is_reused: true } };

  async function open(page: Page, outcome: 'pay' | 'dismiss', replies: { create?: object; verify?: { status?: number; json: object } } = {}) {
    const orders = await mockOrders(page, [pending()]);
    const sent = { created: [] as unknown[], verified: [] as unknown[] };
    await stubRazorpayCheckout(page, outcome);
    await page.route('**/api/v1/payments/create_order', (route) => {
      sent.created.push(route.request().postDataJSON());
      return route.fulfill({ json: replies.create ?? created });
    });
    await page.route('**/api/v1/payments/verify', (route) => {
      sent.verified.push(route.request().postDataJSON());
      return route.fulfill({ status: replies.verify?.status ?? 200, json: replies.verify?.json ?? { success: true, data: {} } });
    });
    await openAccount(page, '/profile?tab=orders');
    // The list has loaded: a test may change what the next load answers from here on.
    const payButton = orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Complete Payment Now' });
    await expect(payButton).toBeVisible();
    return { orders, sent, pay: () => payButton.click() };
  }

  test('a payment that goes through is verified and the list is read again', async ({ page }) => {
    const { orders, sent, pay } = await open(page, 'pay');
    const loads = orders.loads;
    await pay();
    await expect(page.getByText('🎉 Payment verified and order confirmed!')).toBeVisible();
    expect(sent.created).toEqual([{ order_id: 9 }]);
    expect(sent.verified).toEqual([
      { order_id: 9, razorpay_order_id: 'order_e2e1', razorpay_payment_id: 'pay_e2e1', razorpay_signature: expect.any(String) },
    ]);
    await expect.poll(() => orders.loads).toBeGreaterThan(loads);
  });

  test('a payment the merchant is still reviewing, and one that could not be verified', async ({ page }) => {
    // The server answers a payment it sends to review with success and requires_review.
    const run = await open(page, 'pay', { verify: { json: { success: true, data: { requires_review: true } } } });
    await run.pay();
    await expect(page.getByText('Payment requires review. Please check your order status.')).toBeVisible();
    await expect(page.getByText(/verified/i)).toHaveCount(0);

    await page.route('**/api/v1/payments/verify', (route) => route.fulfill({ status: 500, json: { success: false, message: 'boom' } }));
    const loads = run.orders.loads;
    await run.pay();
    await expect(page.getByText("We couldn't confirm your payment yet. If you were charged, don't pay again: your order updates once the bank confirms it.")).toBeVisible();
    await expect.poll(() => run.orders.loads).toBeGreaterThan(loads);
  });

  test('a payment the bank is still confirming is not offered again', async ({ page }) => {
    const run = await open(page, 'pay', { verify: { status: 202, json: { success: true, data: { processing: true } } } });
    // Once the server knows, the order says so on its next load.
    run.orders.orders = [{ ...pending(), payment_awaiting_capture: true }];
    await run.pay();
    await expect(page.getByText('Payment received. We are confirming it with the bank.', { exact: false })).toBeVisible();
    await expect(orderCard(page, 'ORD-E2E-A').getByText('Confirming payment')).toBeVisible();
    await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Complete Payment Now' })).toHaveCount(0);
  });

  test('closing the payment window says so and verifies nothing', async ({ page }) => {
    const { sent, pay } = await open(page, 'dismiss');
    await pay();
    await expect(page.getByText('Payment window was dismissed.')).toBeVisible();
    expect(sent.verified).toEqual([]);
    await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Complete Payment Now' })).toBeEnabled();
  });

  test('a payment the store could not start is reported and the list is read again', async ({ page }) => {
    const { orders, pay } = await open(page, 'pay', { create: { success: false } });
    const loads = orders.loads;
    await pay();
    await expect(page.getByText('Failed to initialize payment gateway. Please try again.')).toBeVisible();
    await expect.poll(() => orders.loads).toBeGreaterThan(loads);
  });

  test('a checkout script that will not load is reported', async ({ page }) => {
    const { pay } = await open(page, 'pay');
    await page.route('https://checkout.razorpay.com/v1/checkout.js', (route) => route.abort());
    await pay();
    await expect(page.getByText('Unable to load payment gateway script. Please check your connection.')).toBeVisible();
    await expect(orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Complete Payment Now' })).toBeEnabled();
  });
});

test('Request return opens the return form for that order', async ({ page }) => {
  await mockOrders(page, [order({ id: 3, order_number: 'ORD-E2E-A', return_options: { eligible: true, deadline: FUTURE, items: [{ order_item_id: 1, returnable_quantity: 1 }] } })]);
  await openAccount(page, '/profile?tab=orders');
  await orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Request return' }).click();
  await expect(page.getByText('Return items from order #ORD-E2E-A')).toBeVisible();
  await page.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(page.getByText('Return items from order #ORD-E2E-A')).toBeHidden();
});

test('the wishlist tab is empty for a new customer, and a failed load is reported', async ({ page }) => {
  await openAccount(page, '/profile?tab=wishlist');
  await expect(page.getByText('No favorites yet')).toBeVisible();
  await page.getByRole('button', { name: 'Explore Products' }).click();
  await expect(page).toHaveURL(/\/products/);

  await page.route('**/api/v1/wishlist', (route) => route.fulfill({ status: 500, json: { success: false, message: 'down' } }));
  await page.goto('/profile?tab=wishlist');
  await expect(page.getByText('Failed to load wishlist').first()).toBeVisible();
});

test.describe('saved addresses', () => {
  const home = address({ id: 1, full_name: 'Asha Rao', is_default: true, address_line_2: 'Flat 4' });
  const abroad = address({ id: 2, full_name: 'Lee Chen', country: 'SG', city: 'Singapore', state: null, postal_code: '018956', address_line_1: '1 Marina Way', phone_number: '+65 8123 4567' });
  const card = (page: Page, name: string) => page.locator('div.rounded-2xl').filter({ has: page.getByRole('heading', { name }) }).last();

  test('each address shows where it is, and the default is marked', async ({ page }) => {
    await mockAddresses(page, [home, abroad]);
    await openAccount(page, '/profile?tab=addresses');

    const asha = card(page, 'Asha Rao');
    await expect(asha.getByText('Default', { exact: true })).toBeVisible();
    await expect(asha.getByText('12 MG Road')).toBeVisible();
    await expect(asha.getByText('Flat 4')).toBeVisible();
    await expect(asha.getByText('Mumbai, Maharashtra')).toBeVisible();
    await expect(asha.getByText('400001')).toBeVisible();
    await expect(asha.getByText('IN · Domestic')).toBeVisible();
    await expect(asha.getByText('📞 9876543210')).toBeVisible();
    await expect(asha.getByRole('button', { name: 'Set as default' })).toHaveCount(0);

    const lee = card(page, 'Lee Chen');
    await expect(lee.getByText('Default', { exact: true })).toHaveCount(0);
    await expect(lee.getByText('SG · International')).toBeVisible();
    await expect(lee.getByText('Singapore')).toBeVisible();
    await expect(lee.getByRole('button', { name: 'Set as default' })).toBeVisible();
  });

  test('another address can be made the default', async ({ page }) => {
    const saved = await mockAddresses(page, [home, abroad]);
    await openAccount(page, '/profile?tab=addresses');
    await card(page, 'Lee Chen').getByRole('button', { name: 'Set as default' }).click();
    await expect(page.getByText('Default address updated')).toBeVisible();
    expect(saved.defaults).toEqual([2]);
    await expect(card(page, 'Lee Chen').getByText('Default', { exact: true })).toBeVisible();
    await expect(card(page, 'Asha Rao').getByText('Default', { exact: true })).toHaveCount(0);
  });

  test('an address is deleted only once the customer agrees', async ({ page }) => {
    const saved = await mockAddresses(page, [home, abroad]);
    await openAccount(page, '/profile?tab=addresses');

    const questions: string[] = [];
    page.once('dialog', (dialog) => { questions.push(dialog.message()); return dialog.dismiss(); });
    await card(page, 'Lee Chen').getByTitle('Delete address').click();
    await expect.poll(() => questions).toEqual(['Are you sure you want to delete this address?']);
    expect(saved.deletes).toEqual([]);
    await expect(card(page, 'Lee Chen')).toBeVisible();

    page.once('dialog', (dialog) => dialog.accept());
    await card(page, 'Lee Chen').getByTitle('Delete address').click();
    await expect(page.getByText('Address deleted')).toBeVisible();
    expect(saved.deletes).toEqual([2]);
    await expect(page.getByRole('heading', { name: 'Lee Chen' })).toHaveCount(0);
  });

  test('a new address is saved and listed; with none saved the page offers one', async ({ page }) => {
    const saved = await mockAddresses(page, []);
    await openAccount(page, '/profile?tab=addresses');
    await expect(page.getByText('No Saved Addresses')).toBeVisible();

    await page.getByRole('button', { name: 'Add Address' }).click();
    await expect(page.getByRole('heading', { name: 'Add New Address' })).toBeVisible();
    // The form checks itself before anything is sent.
    await page.getByRole('button', { name: 'Save Address' }).click();
    await expect(page.getByText('Full Name must be at least 2 characters.')).toBeVisible();
    expect(saved.creates).toEqual([]);

    await page.getByPlaceholder('e.g. John Doe / Priya Sharma').fill('Meera Nair');
    await page.getByPlaceholder('98765 43210').fill('9123456780');
    await page.getByPlaceholder('House/flat no., building, street name').fill('7 Park Street');
    await page.getByPlaceholder('6-digit PIN code').fill('400001');
    await expect(page.getByPlaceholder('Enter city or locality')).toHaveValue('Mumbai');
    await page.getByRole('button', { name: 'Save Address' }).click();

    await expect(page.getByText('Address added successfully')).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Add New Address' })).toBeHidden();
    expect(saved.creates).toEqual([expect.objectContaining({ full_name: 'Meera Nair', phone_number: '9123456780', address_line_1: '7 Park Street', city: 'Mumbai', state: 'Maharashtra', postal_code: '400001', country: 'IN', is_default: false })]);
    await expect(page.getByRole('heading', { name: 'Meera Nair' })).toBeVisible();
    expect(saved.loads).toBeGreaterThan(1);
  });

  test('an address is edited from its own values, and the new-address form starts empty again', async ({ page }) => {
    const saved = await mockAddresses(page, [home]);
    await openAccount(page, '/profile?tab=addresses');

    await card(page, 'Asha Rao').getByTitle('Edit address').click();
    await expect(page.getByRole('heading', { name: 'Edit Address' })).toBeVisible();
    await expect(page.getByPlaceholder('e.g. John Doe / Priya Sharma')).toHaveValue('Asha Rao');
    await page.getByPlaceholder('e.g. John Doe / Priya Sharma').fill('Asha R. Rao');
    await page.getByRole('button', { name: 'Save Address' }).click();
    await expect(page.getByText('Address updated successfully')).toBeVisible();
    expect(saved.updates).toEqual([{ id: 1, body: expect.objectContaining({ full_name: 'Asha R. Rao', address_line_1: '12 MG Road' }) }]);
    await expect(page.getByRole('heading', { name: 'Asha R. Rao' })).toBeVisible();

    // Closing the form without saving, then adding: the form is not left holding the edited address.
    await card(page, 'Asha R. Rao').getByTitle('Edit address').click();
    await page.getByRole('button', { name: 'Cancel', exact: true }).click();
    await page.getByRole('button', { name: 'Add New Address' }).first().click();
    await expect(page.getByRole('heading', { name: 'Add New Address' })).toBeVisible();
    await expect(page.getByPlaceholder('e.g. John Doe / Priya Sharma')).toHaveValue('');
  });

  test('an address the store refuses is reported and the form stays open', async ({ page }) => {
    await mockAddresses(page, []);
    await openAccount(page, '/profile?tab=addresses');
    await page.route((url) => url.pathname === '/api/v1/addresses', (route) =>
      route.request().method() === 'POST' ? route.fulfill({ status: 422, json: { success: false, error: 'Postal code is not served' } }) : route.fallback());

    await page.getByRole('button', { name: 'Add Address' }).click();
    await page.getByPlaceholder('e.g. John Doe / Priya Sharma').fill('Meera Nair');
    await page.getByPlaceholder('98765 43210').fill('9123456780');
    await page.getByPlaceholder('House/flat no., building, street name').fill('7 Park Street');
    await page.getByPlaceholder('6-digit PIN code').fill('400001');
    await expect(page.getByPlaceholder('Enter city or locality')).toHaveValue('Mumbai');
    await page.getByRole('button', { name: 'Save Address' }).click();
    await expect(page.getByText('Postal code is not served')).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Add New Address' })).toBeVisible();
  });

  test('a failed load is reported', async ({ page }) => {
    await page.route((url) => url.pathname === '/api/v1/addresses', (route) => route.fulfill({ status: 500, json: { success: false, message: 'down' } }));
    await openAccount(page, '/profile?tab=addresses');
    await expect(page.getByText('Failed to load saved addresses').first()).toBeVisible();
  });
});

// Deleting the account (Privacy Policy: "Delete Account" with password verification). The API's
// answer is mocked: the seeded customer is needed by the specs that follow.
test.describe('deleting the account', () => {
  const openDelete = async (page: Page) => {
    await openAccount(page);
    await page.getByRole('button', { name: 'Delete account' }).click();
    return page.getByRole('dialog');
  };

  test('asks for the password, and a wrong one deletes nothing', async ({ page }) => {
    await page.route('**/api/v1/me', (route) => route.request().method() === 'DELETE'
      ? route.fulfill({ status: 422, json: { success: false, error: 'Password is incorrect', data: null } })
      : route.fallback());
    const dialog = await openDelete(page);

    await expect(dialog.getByRole('button', { name: 'Delete my account' })).toBeDisabled();
    await dialog.getByLabel('Password').fill('not-my-password');
    await dialog.getByRole('button', { name: 'Delete my account' }).click();

    await expect(dialog.getByText('Password is incorrect')).toBeVisible();
    await expect(page).toHaveURL(/\/profile/);
  });

  test('with the password, deletes the account through DELETE /me and signs the customer out', async ({ page }) => {
    const sent: unknown[] = [];
    const logouts: string[] = [];
    await page.route('**/api/v1/me', (route) => {
      if (route.request().method() !== 'DELETE') return route.fallback();
      sent.push(route.request().postDataJSON());
      // The server ends every session; from now on the old cookie signs nobody in.
      void page.route('**/api/v1/refresh', (refresh) => refresh.fulfill({ status: 401, json: { success: false, error: 'Signed out', data: null } }));
      return route.fulfill({ json: { success: true, data: { deleted: true } } });
    });
    await page.route('**/api/v1/logout', (route) => { logouts.push(route.request().url()); return route.fulfill({ json: { success: true } }); });
    const dialog = await openDelete(page);

    await expect(dialog.getByText('Your orders are kept for the store\'s tax records')).toBeVisible();
    await dialog.getByLabel('Password').fill('e2e-password-123');
    await dialog.getByRole('button', { name: 'Delete my account' }).click();

    await expect(page.getByText('Your account has been deleted')).toBeVisible();
    await expect(page).not.toHaveURL(/\/profile/);
    expect(sent).toEqual([{ password: 'e2e-password-123' }]);
    expect(logouts).toEqual([]);
  });
});
