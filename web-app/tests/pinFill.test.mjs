import { describe, it } from 'node:test';
import assert from 'node:assert';
import { fillFromPin } from '../src/lib/pinFill.ts';

const place = (state, city) => ({ status: 'found', pin: '400001', state, city, states: state ? [state] : [] });

describe('Filling state and city from a PIN', () => {
    it('fills both into an empty form', () => {
        assert.deepStrictEqual(fillFromPin({ state: '', city: '' }, place('Maharashtra', 'Mumbai')), { state: 'Maharashtra', city: 'Mumbai' });
    });

    it('never changes a state or city already there', () => {
        assert.deepStrictEqual(fillFromPin({ state: 'Karnataka', city: 'Mysuru' }, place('Maharashtra', 'Mumbai')), { state: 'Karnataka', city: 'Mysuru' });
    });

    it("leaves the city empty when it belongs to a different state than the one chosen", () => {
        assert.deepStrictEqual(fillFromPin({ state: 'Karnataka', city: '' }, place('Maharashtra', 'Mumbai')), { state: 'Karnataka', city: '' });
    });

    it('fills the city for the state the customer chose when it is the PIN\'s state', () => {
        assert.deepStrictEqual(fillFromPin({ state: 'Maharashtra', city: '' }, place('Maharashtra', 'Mumbai')), { state: 'Maharashtra', city: 'Mumbai' });
    });

    it('fills only what the directory is sure of', () => {
        assert.deepStrictEqual(fillFromPin({ state: '', city: '' }, place('Maharashtra', null)), { state: 'Maharashtra', city: '' });
        assert.deepStrictEqual(fillFromPin({ state: '', city: '' }, place(null, null)), { state: '', city: '' });
    });
});
