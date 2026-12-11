import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';

// tsx compiles JSX to React.createElement, so components rendered here need React in scope.
globalThis.React = React;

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

  // Where each ending of checkout lands (verified, under review, dismissed, verify failed) is
  // checked in the browser: e2e/checkout-flow.spec.ts and e2e/checkout-online-payment.spec.ts.

  it('guest order tokens never reach persistent storage or a URL', () => {
    // Bans, not behaviour: the guest checkout files don't touch localStorage at all (a key built in a
    // variable can't slip past), and never put a token in a query string.
    for (const [file, source] of [['checkout', checkoutSource()], ['order confirmation', orderConfirmationSource()]]) {
      assert.doesNotMatch(source, /localStorage/, `${file} must not use localStorage`);
      assert.doesNotMatch(source, /[?&]guest_token=/i, `${file} must not put the guest token in a URL`);
    }
  });

  it('orderService.getOrder sends X-Guest-Order-Token in request headers', () => {
    const orderServiceContent = fs.readFileSync(path.resolve('src/services/orderService.ts'), 'utf-8');

    assert.match(
      orderServiceContent,
      /headers\['X-Guest-Order-Token'\]\s*=\s*guestToken/,
      'orderService.getOrder must transmit guestToken in X-Guest-Order-Token header'
    );
  });
});

describe('The receipt\'s payment breakdown, rendered', () => {
  const state = { isPaid: true, isCancelled: false, isCashOnDelivery: false, awaitingCashOnDelivery: false, isUnpaid: false,
                  isConfirmingPayment: false, isRequiresReview: false, holdUntil: null };
  const order = { subtotal: '1000.00', discount: '100.00', coupon_code: 'SAVE100', tax: '162.00', shipping_fee: '60.00', total: '1122.00',
                  pricing_details: { tax_inclusive: false } };

  const render = async (overrides = {}, stateOverrides = {}) => {
    const { default: PaymentBreakdown } = await import('../src/components/orderConfirmation/PaymentBreakdown.tsx');
    const html = renderToStaticMarkup(React.createElement(PaymentBreakdown, { order: { ...order, ...overrides }, state: { ...state, ...stateOverrides } }));
    // Each row's label and amount, in order.
    return [...html.matchAll(/<span[^>]*>([^<]+)<\/span>(?:<span[^>]*>)?(?:<span[^>]*>)?([^<]+)</g)].map(([, label, amount]) => [label.trim(), amount.trim()]);
  };

  it('shows each amount against its own label', async () => {
    assert.deepEqual(await render(), [
      ['Subtotal', '₹1,000.00'],
      ['Discount (SAVE100)', '-₹100.00'],
      ['GST', '₹162.00'],
      ['Shipping &amp; Delivery', '₹60.00'],
      ['Total Paid / Payable', '₹1,122.00'],
    ]);
  });

  it('leaves out a zero discount and GST already in the prices, and says when delivery is free', async () => {
    const rows = await render({ discount: '0.00', coupon_code: null, shipping_fee: '0.00', pricing_details: { tax_inclusive: true } });
    assert.deepEqual(rows.map(([label]) => label), ['Subtotal', 'Shipping &amp; Delivery', 'Total Paid / Payable']);
    assert.equal(rows[1][1], 'Free Shipping');
  });

  it('a cash-on-delivery order says what to pay the courier', async () => {
    const rows = await render({}, { isCashOnDelivery: true, awaitingCashOnDelivery: true });
    assert.deepEqual(rows.at(-1), ['To pay on delivery', '₹1,122.00']);
  });
});
