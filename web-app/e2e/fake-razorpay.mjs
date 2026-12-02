// A stand-in for the parts of Razorpay's REST API that checkout uses (create order, fetch and
// capture payment), so the browser tests run offline with no account. The API reaches it through
// RAZORPAY_API_BASE. Payment ids are the order id with "order_" swapped for "pay_" (see
// razorpayStub.ts), and every payment comes back captured for the order's full amount.
import { createServer } from 'node:http';

const port = Number(process.env.FAKE_RAZORPAY_PORT || 4010);
const orders = new Map();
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

const paymentFor = (paymentId) => {
  const order = orders.get(paymentId.replace(/^pay_/, 'order_'));
  if (!order) return null;
  return { id: paymentId, entity: 'payment', order_id: order.id, amount: order.amount, currency: order.currency, status: 'captured' };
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

  if ((match = url.pathname.match(/^\/v1\/payments\/([^/]+)(\/capture)?$/))) {
    const payment = paymentFor(match[1]);
    if (!payment) return send(res, 404, { error: { description: 'The id provided does not exist' } });
    return send(res, 200, payment);
  }

  send(res, 404, { error: { description: `fake Razorpay has no ${req.method} ${url.pathname}` } });
}).listen(port, () => console.log(`fake Razorpay on :${port}`));
