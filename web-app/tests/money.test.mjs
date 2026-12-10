// Money on the client: amounts arrive as exact decimal strings, arithmetic happens in integer
// paise, and every amount shown to a person goes through one formatter.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { toPaise, fromPaise, paiseToDecimal, sumPaise, lineTotalPaise, formatMoney, formatPaise } = await import('../src/lib/money.ts');

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');
const { checkoutFiles, checkoutSource } = await import('./support/checkoutSources.mjs');
const { profileFiles } = await import('./support/profileSources.mjs');
const { orderConfirmationFiles } = await import('./support/orderConfirmationSources.mjs');
const { cartFiles, cartSource } = await import('./support/cartSources.mjs');
const { orderDetailsFiles } = await import('./support/orderDetailsSources.mjs');

describe('MONEY-01 — reading and adding amounts exactly', () => {
  it('reads API decimal strings and plain numbers into whole paise', () => {
    assert.equal(toPaise('1899.5'), 189950);
    assert.equal(toPaise('1899.50'), 189950);
    assert.equal(toPaise('0.1'), 10);
    assert.equal(toPaise(49.99), 4999);
    assert.equal(toPaise('-12.30'), -1230);
    assert.equal(toPaise('.5'), 50);
  });

  it('rounds half-up to the paisa like the server (BigDecimal ROUND_HALF_UP), not like floats', () => {
    // 1.005 * 100 is 100.49999… as a float; the server rounds the decimal 1.005 to 1.01.
    assert.equal(toPaise(1.005), 101);
    assert.equal(toPaise('1.005'), 101);
    assert.equal(toPaise('1.004'), 100);
    assert.equal(toPaise('-1.005'), -101);
  });

  it('treats missing or unreadable values as zero', () => {
    assert.equal(toPaise(null), 0);
    assert.equal(toPaise(undefined), 0);
    assert.equal(toPaise(''), 0);
    assert.equal(toPaise('abc'), 0);
    assert.equal(toPaise(Number.NaN), 0);
  });

  it('adds without float error', () => {
    assert.equal(0.1 + 0.2 === 0.3, false, 'the float problem this module exists for');
    assert.equal(sumPaise(['0.1', '0.2']), 30);
    assert.equal(paiseToDecimal(sumPaise(['0.1', 0.2])), '0.30');
    assert.equal(lineTotalPaise('19.99', 3), 5997);
    assert.equal(lineTotalPaise('19.99', 0), 0);
  });

  it('writes paise back as the decimal strings the API accepts', () => {
    assert.equal(paiseToDecimal(189950), '1899.50');
    assert.equal(paiseToDecimal(5), '0.05');
    assert.equal(paiseToDecimal(0), '0.00');
    assert.equal(paiseToDecimal(-1230), '-12.30');
    assert.equal(fromPaise(189950), 1899.5);
  });
});

describe('MONEY-02 — showing amounts', () => {
  it('uses the rupee sign and Indian grouping, dropping .00 on whole amounts', () => {
    assert.equal(formatMoney('1234567.5'), '₹12,34,567.50');
    assert.equal(formatMoney('1899'), '₹1,899');
    assert.equal(formatMoney('1899.00'), '₹1,899');
    assert.equal(formatMoney(null), '₹0');
  });

  it('always shows paise on invoices and order breakdowns when asked', () => {
    assert.equal(formatMoney('1899', { showPaise: true }), '₹1,899.00');
    assert.equal(formatPaise(5, { showPaise: true }), '₹0.05');
  });
});

describe('MONEY-03 — where money is calculated', () => {
  it('the cart and checkout show the server\'s totals and add nothing up', () => {
    const context = read('src/contexts/CartContext.tsx');
    assert.match(context, /const summary = isAuthenticated \? cart\?\.summary \?\? null : guestSummary;/);
    assert.match(context, /cartService\.summary\(lines\)/, 'a guest cart is priced by the server');
    assert.doesNotMatch(context, /sumPaise|subtotalPaise/);

    const cart = cartSource();
    assert.match(cart, /formatMoney\(summary\.total\)/);
    assert.match(cart, /formatMoney\(summary\.free_shipping_remaining\)/);
    assert.doesNotMatch(cart, /toLocaleString|toFixed|Free shipping at ₹1,000|policies|flatRate/);

    // The amounts shown are the server's quote, else the cart's estimate; the order is sent with the total shown.
    assert.match(read('src/hooks/useOrderQuote.ts'), /const shown = authoritativeQuote \?\? summary;/);
    assert.match(read('src/lib/checkout.ts'), /expected_total: paiseToDecimal\(totalPaise\)/);
    assert.doesNotMatch(checkoutSource(), /toFixed\(|taxRate|flatRatePaise|thresholdPaise/);
  });

  it('a price change at checkout is about the items, not the delivery charge for the address', () => {
    assert.match(read('src/lib/checkout.ts'), /if \(summary && quoteSubtotalPaise !== toPaise\(summary\.subtotal\)\)/);
  });

  it('the guest cart stores exact decimal strings and computes line totals in paise', () => {
    const guest = ['src/services/guestCart.ts', 'src/services/guestCartStorage.ts', 'src/services/guestCartMerge.ts'].map(read).join('\n');
    assert.match(guest, /return paiseToDecimal\(lineTotalPaise\(price, quantity\)\);/);
    assert.doesNotMatch(guest, /toFixed\(2\)/);
  });

  it('no screen formats money by hand', () => {
    const files = [
      'src/pages/ProductDetail.tsx',
      'src/components/ProductCard.tsx',
      'src/components/orders/OrderDataGrid.tsx', 'src/components/orders/OrderGstDetails.tsx',
      'src/components/chat/ChatProductCard.tsx', 'src/pages/admin/AdminOrders.tsx',
      ...checkoutFiles(),
      ...profileFiles(),
      ...orderConfirmationFiles(),
      ...cartFiles(),
      ...orderDetailsFiles(),
    ];
    for (const file of files) {
      assert.doesNotMatch(read(file), /₹\{|toFixed\(2\)|\$\$\{/, file);
    }
  });

  it('prices typed by the admin are sent exactly as typed, with at most two decimals', () => {
    const modal = read('src/lib/productDraft.ts');
    assert.match(modal, /price: v\.price === "" \? undefined : v\.price\.trim\(\)/);
    assert.match(modal, /\\d\+\(\\\.\\d\{1,2\}\)\?\$/);
  });
});
