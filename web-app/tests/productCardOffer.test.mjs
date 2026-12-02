import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { cardOffer, activeVariants, defaultVariant, mrpDiscount } = await import('../src/lib/productVariants.ts');

const variant = (price, stock, extra = {}) => ({ id: `${price}-${stock}`, name: 'V', sku: `S-${price}-${stock}`, price, stock, ...extra });
const offer = (variants, price) => cardOffer({ variants, price });

describe('What a product card offers', () => {
  it('one size in stock: its price, and it can be added from the card', () => {
    const result = offer([variant('499.00', 5)]);
    assert.deepEqual({ ...result, quickAddVariant: result.quickAddVariant?.sku }, { price: '499.00', hasRange: false, inStock: true, quickAddVariant: 'S-499.00-5', mrp: null });
  });

  it('several sizes: the lowest price in stock, "From" when they differ, and the page to choose on', () => {
    const result = offer([variant('2500.00', 3), variant('400.00', 2), variant('900.00', 0)]);
    assert.equal(result.price, '400.00');
    assert.equal(result.hasRange, true);
    assert.equal(result.inStock, true);
    assert.equal(result.quickAddVariant, null);
  });

  it('sizes at one price show no "From"', () => {
    assert.equal(offer([variant('500', 1), variant('500.00', 1)]).hasRange, false);
  });

  it('a sold-out size does not set the price while another is in stock', () => {
    const result = offer([variant('100.00', 0), variant('800.00', 4)]);
    assert.equal(result.price, '800.00');
    assert.equal(result.hasRange, false);
  });

  it('out of stock only when every size is, and then the lowest price is shown', () => {
    const result = offer([variant('300.00', 0), variant('200.00', 0)]);
    assert.deepEqual({ price: result.price, inStock: result.inStock, quickAddVariant: result.quickAddVariant }, { price: '200.00', inStock: false, quickAddVariant: null });
  });

  it('a switched-off size does not count', () => {
    const result = offer([variant('100.00', 9, { is_active: false }), variant('800.00', 4)]);
    assert.equal(result.price, '800.00');
    assert.equal(result.quickAddVariant?.sku, 'S-800.00-4');
    assert.equal(activeVariants([variant('1', 1, { is_active: false })]).length, 0);
  });

  it('a product with no usable sizes falls back to its own price and is out of stock', () => {
    assert.deepEqual(offer([], '650.00'), { price: '650.00', hasRange: false, inStock: false, quickAddVariant: null, mrp: null });
    assert.deepEqual(offer(undefined, undefined), { price: 0, hasRange: false, inStock: false, quickAddVariant: null, mrp: null });
  });
});

describe('The size a product page starts on', () => {
  const start = (variants) => defaultVariant(variants)?.sku;

  it('is the cheapest size in stock, not a cheaper one that is sold out', () => {
    assert.equal(start([variant('100.00', 0), variant('800.00', 4), variant('500.00', 2)]), 'S-500.00-2');
  });

  it('is never a switched-off size, however cheap', () => {
    assert.equal(start([variant('100.00', 9, { is_active: false }), variant('800.00', 4)]), 'S-800.00-4');
  });

  it('falls back to the cheapest size when everything is sold out', () => {
    assert.equal(start([variant('300.00', 0), variant('200.00', 0)]), 'S-200.00-0');
  });

  it('is nothing when there are no usable sizes', () => {
    assert.equal(defaultVariant([variant('1.00', 5, { is_active: false })]), null);
    assert.equal(defaultVariant([]), null);
    assert.equal(defaultVariant(undefined), null);
  });
});

describe('MRP beside a price', () => {
  it('shows the MRP and the whole percent off, rounded down so it is never overstated', () => {
    assert.deepEqual(mrpDiscount('499.00', '799.00'), { mrp: '799.00', percentOff: 37 });
    assert.deepEqual(mrpDiscount('1.99', '3.00'), { mrp: '3.00', percentOff: 33 });
  });

  it('a discount under 1% keeps the struck MRP but no percent', () => {
    assert.deepEqual(mrpDiscount('999.00', '1000.00'), { mrp: '1000.00', percentOff: 0 });
  });

  it('nothing when there is no MRP or it is not above the price', () => {
    assert.equal(mrpDiscount('499', null), null);
    assert.equal(mrpDiscount('499', undefined), null);
    assert.equal(mrpDiscount('499', '499.00'), null);
    assert.equal(mrpDiscount('499', '450'), null);
  });

  it('a card carries the MRP of the size whose price it shows', () => {
    const result = offer([variant('900.00', 2, { mrp: '1200.00' }), variant('400.00', 2, { mrp: '500.00' })]);
    assert.equal(result.price, '400.00');
    assert.equal(result.mrp, '500.00');
  });
});
