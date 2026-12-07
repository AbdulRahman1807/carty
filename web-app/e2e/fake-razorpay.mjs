// A stand-in for the parts of Razorpay's REST API that checkout and refunds use (create order,
// fetch and capture payment, refund and list refunds), so the browser tests run offline with no
// account. The API reaches it through RAZORPAY_API_BASE. Payment ids are the order id with
// "order_" swapped for "pay_" (see razorpayStub.ts), and every payment is captured for the
// order's full amount. Refunds are processed at once, up to what has not been refunded yet.
import { createServer } from 'node:http';

const port = Number(process.env.FAKE_RAZORPAY_PORT || 4010);
const orders = new Map();
const refunds = new Map();
const refundsByKey = new Map();
let nextId = 1;

const send = (res, status, body) => {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
};

const readJson = (req) =>
  new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => (raw += chunk));
    req.on('end', () => {
      try { resolve(raw ? JSON.parse(raw) : {}); } catch { resolve({}); }
    });
  });

const refundsOf = (paymentId) => [...refunds.values()].filter((refund) => refund.payment_id === paymentId);

const paymentFor = (paymentId) => {
  const order = orders.get(paymentId.replace(/^pay_/, 'order_'));
  if (!order) return null;
  const amountRefunded = refundsOf(paymentId).reduce((sum, refund) => sum + refund.amount, 0);
  const status = amountRefunded >= order.amount ? 'refunded' : amountRefunded > 0 ? 'partially_refunded' : 'captured';
  return { id: paymentId, entity: 'payment', order_id: order.id, amount: order.amount, amount_refunded: amountRefunded, currency: order.currency, status };
};

createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  let match;

  if (req.method === 'GET' && url.pathname === '/health') return send(res, 200, { ok: true });

  if (req.method === 'POST' && url.pathname === '/v1/orders') {
    const body = await readJson(req);
    const order = { id: `order_e2e${nextId++}`, entity: 'order', amount: body.amount, currency: body.currency || 'INR', receipt: body.receipt, status: 'created' };
    orders.set(order.id, order);
    return send(res, 200, order);
  }

  if ((match = url.pathname.match(/^\/v1\/payments\/([^/]+)(\/capture|\/refund|\/refunds)?$/))) {
    const [, paymentId, action] = match;
    const payment = paymentFor(paymentId);
    if (!payment) return send(res, 404, { error: { description: 'The id provided does not exist' } });

    if (req.method === 'POST' && action === '/refund') {
      const body = await readJson(req);
      const key = req.headers['x-refund-idempotency'];
      if (key && refundsByKey.has(key)) return send(res, 200, refundsByKey.get(key));

      const amount = Number(body.amount ?? payment.amount - payment.amount_refunded);
      if (!(amount > 0) || amount > payment.amount - payment.amount_refunded) {
        return send(res, 400, { error: { description: 'The refund amount provided is greater than the amount captured' } });
      }
      const refund = { id: `rfnd_e2e${nextId++}`, entity: 'refund', payment_id: paymentId, amount, currency: payment.currency, status: 'processed', notes: body.notes || {}, created_at: Math.floor(Date.now() / 1000) };
      refunds.set(refund.id, refund);
      if (key) refundsByKey.set(key, refund);
      return send(res, 200, refund);
    }
    if (action === '/refunds') {
      const items = refundsOf(paymentId);
      return send(res, 200, { entity: 'collection', count: items.length, items });
    }
    return send(res, 200, payment);
  }

  if ((match = url.pathname.match(/^\/v1\/refunds\/([^/]+)$/))) {
    const refund = refunds.get(match[1]);
    return refund ? send(res, 200, refund) : send(res, 404, { error: { description: 'The id provided does not exist' } });
  }

  send(res, 404, { error: { description: `fake Razorpay has no ${req.method} ${url.pathname}` } });
}).listen(port, () => console.log(`fake Razorpay on :${port}`));
