// The product page's quantity stepper (src/lib/productVariants.ts): it can't go past the stock of
// the chosen variant, so a shopper learns the limit there, not when the order is refused.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { quantityWithin } = await import('../src/lib/productVariants.ts');

describe('quantityWithin', () => {
  it('keeps the quantity between 1 and what is in stock', () => {
    assert.equal(quantityWithin(3, 5), 3);
    assert.equal(quantityWithin(6, 5), 5);
    assert.equal(quantityWithin(0, 5), 1);
  });

  it('is 1 when nothing is in stock or no variant is chosen (the buttons say sold out)', () => {
    assert.equal(quantityWithin(4, 0), 1);
    assert.equal(quantityWithin(4, undefined), 1);
  });
});
