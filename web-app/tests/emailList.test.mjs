// web-app/tests/emailList.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { parseEmailList, notificationEmailsError, MAX_NOTIFICATION_EMAILS } from '../src/utils/emailList.ts';

describe('Order notification email list', () => {
  test('splits on commas, semicolons and new lines, dropping blanks', () => {
    assert.deepEqual(parseEmailList(' a@x.com, b@y.com;c@z.com\n\n , '), ['a@x.com', 'b@y.com', 'c@z.com']);
    assert.deepEqual(parseEmailList(''), []);
  });

  test('an empty list is valid (staff emails then go to the support email)', () => {
    assert.equal(notificationEmailsError(''), null);
  });

  test('flags invalid addresses and too many addresses', () => {
    assert.match(notificationEmailsError('a@x.com, nope'), /Not a valid email: nope/);
    const many = Array.from({ length: MAX_NOTIFICATION_EMAILS + 1 }, (_, i) => `s${i}@x.com`).join(',');
    assert.match(notificationEmailsError(many), /at most 5/);
    assert.equal(notificationEmailsError('a@x.com, b@y.com'), null);
  });
});
