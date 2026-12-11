// What the storefront promises about shipping and returns (src/lib/policies.ts): a store that
// turns free shipping or returns off (0) promises neither.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { freeShippingThreshold, returnWindowDays } = await import('../src/lib/policies.ts');

describe('freeShippingThreshold', () => {
  it('is the amount when the store offers free shipping', () => {
    assert.equal(freeShippingThreshold({ free_shipping_threshold: '999.0' }), '999.0');
  });

  it('is null when free shipping is off, unset or unreadable', () => {
    for (const value of [null, undefined, '0.0', 0, '-5', 'lots']) {
      assert.equal(freeShippingThreshold({ free_shipping_threshold: value }), null, String(value));
    }
    assert.equal(freeShippingThreshold(undefined), null);
  });
});

describe('returnWindowDays', () => {
  it('is the number of days when the store takes returns', () => {
    assert.equal(returnWindowDays({ return_window_days: 10 }), 10);
  });

  it('is null when the store takes no returns', () => {
    for (const value of [0, null, undefined]) assert.equal(returnWindowDays({ return_window_days: value }), null, String(value));
  });
});
