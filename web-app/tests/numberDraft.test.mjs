// The rules behind the number fields that can be cleared and retyped (src/lib/numberDraft.ts).
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { parseNumberDraft, settleNumberDraft } from '../src/lib/numberDraft.ts';

describe('Typed number text', () => {
  test('is passed up only when it is a number within the rule', () => {
    assert.equal(parseNumberDraft('12'), 12);
    assert.equal(parseNumberDraft(' 7.5 '), 7.5);
    assert.equal(parseNumberDraft('0', { min: 0 }), 0);
  });

  test('is not passed up while the person is still typing it', () => {
    for (const text of ['', '  ', '-', 'abc', '1e', 'Infinity']) assert.equal(parseNumberDraft(text), null, text);
    assert.equal(parseNumberDraft('-1', { min: 0 }), null);
    assert.equal(parseNumberDraft('91', { max: 90 }), null);
    assert.equal(parseNumberDraft('2.5', { integer: true }), null);
  });
});

describe('A number field when the person leaves it', () => {
  test('goes back to the last good value when it is empty or unreadable', () => {
    assert.equal(settleNumberDraft('', 14, { min: 0, max: 90 }), 14);
    assert.equal(settleNumberDraft('-', 14), 14);
    assert.equal(settleNumberDraft('abc', 3), 3);
  });

  test('moves an out-of-range number to the nearest limit, and a fraction to a whole number', () => {
    assert.equal(settleNumberDraft('500', 1, { min: 1, max: 12 }), 12);
    assert.equal(settleNumberDraft('0', 5, { min: 1, max: 12 }), 1);
    assert.equal(settleNumberDraft('3.9', 1, { min: 1, max: 12, integer: true }), 3);
    assert.equal(settleNumberDraft('3.9', 1, { min: 0 }), 3.9);
  });

  test('keeps zero when zero is allowed (free shipping, no returns)', () => {
    assert.equal(settleNumberDraft('0', 50, { min: 0 }), 0);
  });
});
