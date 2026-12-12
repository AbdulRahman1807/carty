// The product field screens' rules that need no screen (src/lib/productFields.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { choicesFrom, fieldPayload, moved, categoryNames, emptyField, missingChoices } = await import('../src/lib/productFields.ts');
const { ADMIN_NAV_ITEMS, ROUTES } = await import('../src/config/routes.constants.ts');

describe('product fields', () => {
  it('reads which values a refused pick list lacks, and nothing from other failures', () => {
    const refused = { response: { data: { error: 'no', data: { missing_choices: ['Silk'] } } } };

    assert.deepEqual(missingChoices(refused), ['Silk']);
    assert.deepEqual(missingChoices({ response: { data: { error: 'no' } } }), []);
    assert.deepEqual(missingChoices(new Error('offline')), []);
    assert.deepEqual(missingChoices(null), []);
  });

  it('has its own admin page beside Categories, for staff too', () => {
    const categories = ADMIN_NAV_ITEMS.findIndex((item) => item.path === ROUTES.ADMIN_CATEGORY);
    const next = ADMIN_NAV_ITEMS[categories + 1];

    assert.deepEqual([next.label, next.path, next.ownerOnly], ['Product fields', '/admin/product-fields', false]);
  });

  it('reads one choice per line, without blank lines or outer spaces', () => {
    assert.deepEqual(choicesFrom(' S \n\nExtra large\r\nM\n  '), ['S', 'Extra large', 'M']);
  });

  it('sends only what the kind uses', () => {
    const form = { ...emptyField(), label: ' Size ', choices: 'S\nM', unit: ' mm ', filterable: true, category_ids: [3] };

    assert.deepEqual(fieldPayload({ ...form, kind: 'pick_list' }),
      { label: 'Size', kind: 'pick_list', choices: ['S', 'M'], unit: '', filterable: true, all_products: false, category_ids: [3] });
    assert.deepEqual(fieldPayload({ ...form, kind: 'number' }),
      { label: 'Size', kind: 'number', choices: [], unit: 'mm', filterable: false, all_products: false, category_ids: [3] });
    assert.deepEqual(fieldPayload({ ...form, kind: 'text' }),
      { label: 'Size', kind: 'text', choices: [], unit: '', filterable: false, all_products: false, category_ids: [3] });
  });

  it('moves one entry up or down', () => {
    assert.deepEqual(moved([1, 2, 3], 2, -1), [1, 3, 2]);
    assert.deepEqual(moved([1, 2, 3], 0, 1), [2, 1, 3]);
  });

  it('names a category with its parents, in name order, and survives a loop', () => {
    const categories = [
      { id: 1, name: 'Knives', parent_id: null },
      { id: 2, name: 'Chef', parent_id: 1 },
      { id: 3, name: 'Apparel' },
      { id: 4, name: 'Loop', parent_id: 4 },
    ];

    assert.deepEqual(categoryNames(categories).map(({ name }) => name), ['Apparel', 'Knives', 'Knives › Chef', 'Loop']);
  });
});
