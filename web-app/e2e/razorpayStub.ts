import { createHmac } from 'node:crypto';
import type { Page } from '@playwright/test';
import { RAZORPAY_KEY_SECRET } from './constants';

// Stands in for Razorpay's checkout.js. Opening it either "pays" (calls the handler with a payment
// id and the HMAC signature Razorpay would send) or closes the window (modal.ondismiss).
// The payment id pairs with fake-razorpay.mjs, which reports it captured.
export async function stubRazorpayCheckout(page: Page, outcome: 'pay' | 'dismiss') {
  await page.exposeFunction('__e2eSignPayment', (orderId: string, paymentId: string) =>
    createHmac('sha256', RAZORPAY_KEY_SECRET).update(`${orderId}|${paymentId}`).digest('hex'),
  );
  await page.route('https://checkout.razorpay.com/v1/checkout.js', (route) =>
    route.fulfill({
      contentType: 'application/javascript',
      body: `
        window.Razorpay = function (options) {
          this.open = async function () {
            if (${JSON.stringify(outcome)} === 'dismiss') return options.modal.ondismiss();
            const paymentId = options.order_id.replace(/^order_/, 'pay_');
            const signature = await window.__e2eSignPayment(options.order_id, paymentId);
            options.handler({ razorpay_order_id: options.order_id, razorpay_payment_id: paymentId, razorpay_signature: signature });
          };
        };
      `,
    }),
  );
}
