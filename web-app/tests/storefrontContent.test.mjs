// web-app/tests/storefrontContent.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { toRailsFormData } from '../src/utils/railsFormData.ts';
import { describeSchedule, fromLocalInput, toLocalInput } from '../src/utils/schedule.ts';

describe('Forms sent to the content API', () => {
  test('nested rules, lists and empty values use Rails param names', () => {
    const form = toRailsFormData('collection', {
      name: 'Summer sale',
      is_active: false,
      rules: { min_price: '500', category_ids: [3, 7] },
      ends_at: null,
      image: undefined,
    });
    assert.deepEqual([...form.entries()], [
      ['collection[name]', 'Summer sale'],
      ['collection[is_active]', 'false'],
      ['collection[rules][min_price]', '500'],
      ['collection[rules][category_ids][]', '3'],
      ['collection[rules][category_ids][]', '7'],
      ['collection[ends_at]', ''],
    ]);
  });

  test('files are attached as files', () => {
    const file = new File(['x'], 'banner.jpg', { type: 'image/jpeg' });
    const form = toRailsFormData('banner', { image: file });
    assert.equal(form.get('banner[image]').name, 'banner.jpg');
  });
});

describe('Schedule times', () => {
  test('a local datetime-local value survives the trip to UTC and back', () => {
    // Any time zone, including half-hour ones like India (10:30 IST is 05:00 UTC).
    const iso = fromLocalInput('2026-11-20T10:30');
    assert.match(iso, /^2026-11-\d{2}T\d{2}:\d{2}:00\.000Z$/);
    assert.equal(new Date(iso).getTime(), new Date(2026, 10, 20, 10, 30).getTime());
    assert.equal(toLocalInput(iso), '2026-11-20T10:30');
  });

  test('empty or invalid values mean "no time set"', () => {
    assert.equal(fromLocalInput(''), null);
    assert.equal(toLocalInput(null), '');
    assert.equal(toLocalInput('not a date'), '');
  });

  test('schedules read naturally', () => {
    assert.equal(describeSchedule(null, null), 'Always on');
    assert.match(describeSchedule('2026-11-20T04:30:00Z', null), /^From /);
    assert.match(describeSchedule(null, '2026-11-25T18:29:00Z'), /^Until /);
    assert.match(describeSchedule('2026-11-20T04:30:00Z', '2026-11-25T18:29:00Z'), / – /);
  });
});
