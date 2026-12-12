// The shop's filters on the store's product fields (src/lib/listing.ts): spec[<key>][]=value.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { listingFilters, hasListingFilters, specParam, pickedValues, pickedCount, togglePick, changedQuery } = await import('../src/lib/listing.ts');

const query = (...pairs) => new URLSearchParams(pairs);

describe('field filters in a listing address', () => {
  it('reads every value picked for each field, whole', () => {
    const { specs } = listingFilters(query(['spec[brand][]', 'Acme'], ['spec[fit][]', ' Slim '], ['spec[brand][]', 'Smith, Jones & Co']));

    assert.deepEqual(specs, { brand: ['Acme', 'Smith, Jones & Co'], fit: ['Slim'] });
    assert.equal(hasListingFilters(listingFilters(query(['spec[brand][]', 'Acme']))), true);
    assert.equal(pickedCount(specs), 3);
  });

  it('ignores empty values and other shapes of the parameter', () => {
    const filters = listingFilters(query(['spec[brand][]', ' '], ['spec', 'x'], ['spec[fit]', 'Slim'], ['brand', 'Acme']));

    assert.deepEqual(filters.specs, {});
    assert.equal(hasListingFilters(filters), false);
  });

  it('takes a field whose key is also a word every object has', () => {
    const { specs } = listingFilters(query(['spec[constructor][]', 'a'], ['spec[__proto__][]', 'b']));

    assert.deepEqual(pickedValues(specs, 'constructor'), ['a']);
    assert.deepEqual(pickedValues(specs, '__proto__'), ['b']);
    assert.deepEqual(pickedValues({}, 'constructor'), []);
  });

  it('names the parameter a field’s values go in', () => {
    assert.equal(specParam('blade-steel'), 'spec[blade-steel][]');
  });
});

describe('togglePick', () => {
  it('adds a value, or takes it out whatever its capitals', () => {
    assert.deepEqual(togglePick(['Acme'], 'Zed'), ['Acme', 'Zed']);
    assert.deepEqual(togglePick(['acme', 'Zed'], 'Acme'), ['Zed']);
    assert.deepEqual(togglePick([], 'Acme'), ['Acme']);
  });
});

describe('changedQuery', () => {
  const from = '?search=tee&page=3&spec%5Bbrand%5D%5B%5D=Acme&spec%5Bfit%5D%5B%5D=Slim';

  it('writes a list as one parameter each, and goes back to the first page', () => {
    const next = changedQuery(from, { 'spec[brand][]': ['Acme', 'Zed'] });

    assert.deepEqual(next.getAll('spec[brand][]'), ['Acme', 'Zed']);
    assert.deepEqual(next.getAll('spec[fit][]'), ['Slim']);
    assert.equal(next.get('search'), 'tee');
    assert.equal(next.get('page'), null);
  });

  it('removes a parameter given an empty list, null or nothing', () => {
    const next = changedQuery(from, { 'spec[brand][]': [], 'spec[fit][]': null, search: '' });

    assert.equal(next.toString(), '');
  });
});
