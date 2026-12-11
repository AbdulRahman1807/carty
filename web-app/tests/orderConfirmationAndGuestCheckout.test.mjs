import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { checkoutSource, read } = await import('./support/checkoutSources.mjs');
const { orderConfirmationSource } = await import('./support/orderConfirmationSources.mjs');

describe('UX-01 — Order Confirmation & Guest Checkout Receipt Architecture', () => {
  it('routes.constants.ts exports ORDER_CONFIRMATION route and getOrderConfirmationRoute helper', async () => {
    const { ROUTES, getOrderConfirmationRoute } = await import('../src/config/routes.constants.ts');

    assert.equal(ROUTES.ORDER_CONFIRMATION, '/order-confirmation/:orderNumber');
    assert.equal(typeof getOrderConfirmationRoute, 'function');
    assert.equal(getOrderConfirmationRoute('ORD-1234-ABCD'), '/order-confirmation/ORD-1234-ABCD');
    assert.equal(getOrderConfirmationRoute('ORD 1234#5'), '/order-confirmation/ORD%201234%235');
  });

  it('OrderConfirmation.tsx exports a valid component function', async () => {
    const orderConfirmationModule = await import('../src/pages/OrderConfirmation.tsx');
    assert.equal(
      typeof orderConfirmationModule.default,
      'function',
      'OrderConfirmation must export a default React component function'
    );
  });

  it('routes.ts registers ORDER_CONFIRMATION inside the storefront layout, rendered in the browser only', async () => {
    const { findRoute, STOREFRONT_LAYOUT, CLIENT_ONLY_LAYOUT } = await import('./support/routeTable.mjs');
    const { ROUTES } = await import('../src/config/routes.constants.ts');
    const route = await findRoute((candidate) => `/${candidate.path}` === ROUTES.ORDER_CONFIRMATION);

    assert.ok(route, 'the order confirmation route must be registered');
    assert.equal(route.file, 'pages/OrderConfirmation.tsx');
    // A personal page: inside the storefront chrome, but never rendered on the server or indexed.
    assert.deepEqual(route.ancestors, [STOREFRONT_LAYOUT, CLIENT_ONLY_LAYOUT]);
  });

  it('checkout transitions to getOrderConfirmationRoute across successful, review, failed, and dismissed states', () => {
    // Guest checkout must NOT blindly navigate guests to HOME
    assert.doesNotMatch(
      checkoutSource(),
      /navigate\(isAuthenticated\s*\?\s*ROUTES\.ORDERS\s*:\s*ROUTES\.HOME\)/,
      'Checkout must not redirect guest orders to HOME without confirmation'
    );

    // Every ending of an order goes to the dedicated confirmation route, with what happened
    const placing = read('src/hooks/usePlaceOrder.ts');
    assert.match(placing, /getOrderConfirmationRoute\(targetOrderNumber\)/);
    assert.match(placing, /goToConfirmation\(end\.confirmation\)/, 'a verified payment, a payment under review');
    assert.match(placing, /goToConfirmation\(\{ paymentDismissed: true \}\)/);
    assert.match(placing, /goToConfirmation\(\{ paymentVerifyError: true \}\)/);
    // ...and what a verified or reviewed payment tells it is decided in one place (tests/checkoutRules.test.mjs)
    assert.match(read('src/lib/checkout.ts'), /confirmation: \{ paymentSuccess: true \}/);
    assert.match(read('src/lib/checkout.ts'), /confirmation: \{ paymentReview: true \}/);
  });

  it('checkout and OrderConfirmation.tsx enforce security invariants for guest tokens', () => {
    const checkoutContent = checkoutSource();
    const confirmationContent = orderConfirmationSource();

    // Never store guest order bearer tokens in persistent browser storage (localStorage)
    assert.doesNotMatch(
      checkoutContent,
      /localStorage\.setItem\([^)]*guest_order_token/i,
      'Must NOT persist guest order tokens in persistent localStorage'
    );
    assert.doesNotMatch(
      confirmationContent,
      /localStorage\.setItem\([^)]*guest_order_token/i,
      'Must NOT persist guest order tokens in persistent localStorage'
    );

    // Uses ephemeral tab-scoped sessionStorage or router location state
    assert.match(read('src/hooks/usePlaceOrder.ts'), /sessionStorage\.setItem\(`guest_order_token_\$\{targetOrderNumber\}`,\s*guestToken\)/);
    assert.match(confirmationContent, /sessionStorage\.getItem\(`guest_order_token_\$\{orderNumber\}`\)/);

    // Never appends raw guest tokens to URL query strings
    assert.doesNotMatch(
      checkoutContent,
      /\?guest_token=/i,
      'Guest token must not be placed in URL query strings'
    );
    assert.doesNotMatch(
      confirmationContent,
      /\?guest_token=/i,
      'Guest token must not be placed in URL query strings'
    );
  });

  it('orderService.getOrder sends X-Guest-Order-Token in request headers', () => {
    const orderServiceContent = fs.readFileSync(path.resolve('src/services/orderService.ts'), 'utf-8');

    assert.match(
      orderServiceContent,
      /headers\['X-Guest-Order-Token'\]\s*=\s*guestToken/,
      'orderService.getOrder must transmit guestToken in X-Guest-Order-Token header'
    );
  });

  it('OrderConfirmation.tsx includes complete itemization, financial breakdown, tracking, and recovery actions', () => {
    const confirmationContent = orderConfirmationSource();

    // Header and status badges
    assert.match(confirmationContent, /getStatusBadge/);
    assert.match(confirmationContent, /getPaymentStatusBadge/);
    assert.match(confirmationContent, /copyOrderNumber/);

    // Itemized products and financial summary
    assert.match(confirmationContent, /order\.order_items/);
    assert.match(confirmationContent, /item\.product_name/);
    assert.match(confirmationContent, /order\.subtotal/);
    assert.match(confirmationContent, /order\.discount/);
    assert.match(confirmationContent, /order\.tax/);
    assert.match(confirmationContent, /order\.shipping_fee/);
    assert.match(confirmationContent, /order\.total/);

    // Shipping address privacy and display
    assert.match(confirmationContent, /order\.shipping_address/);
    assert.match(confirmationContent, /order\.shipping_address\.full_name/);
    assert.match(confirmationContent, /order\.shipping_address\.address/);

    // Payment retry and refresh actions: paying again goes through the one payment flow
    // (hooks/useResumePayment, then useRazorpayPayment), as from the account.
    assert.match(confirmationContent, /useResumePayment\(refreshOrder/);
    assert.match(read('src/hooks/useRazorpayPayment.ts'), /PaymentAPI\.createOrder\(orderId, guestToken\)/);
    assert.match(confirmationContent, /Check for Updates/);

    // Clear next actions
    assert.match(confirmationContent, /Continue Shopping/);
    // The GST tax invoice is the server's PDF, not a print of this page.
    assert.match(confirmationContent, /Download tax invoice/);
    assert.match(confirmationContent, /orderService\.downloadInvoice/);
    assert.doesNotMatch(confirmationContent, /window\.print/);
  });
});
