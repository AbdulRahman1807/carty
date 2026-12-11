// The category form's rules that need no screen (src/lib/categoryForm.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { categoryFormData, parentChoices } = await import('../src/lib/categoryForm.ts');

describe('category form', () => {
  it('sends "no parent" as an empty parent, and leaves out a parent it was not given', () => {
    assert.equal(categoryFormData({ name: 'Shirts', parent_id: null }).get('category[parent_id]'), '');
    assert.equal(categoryFormData({ name: 'Shirts', parent_id: 4 }).get('category[parent_id]'), '4');
    assert.equal(categoryFormData({ is_active: false }).has('category[parent_id]'), false);
  });

  it('offers as a parent any category but the one edited and those under it, at any depth', () => {
    const categories = [
      { id: 1, name: 'Clothing', parent_id: null },
      { id: 2, name: 'Shirts', parent_id: 1 },
      { id: 3, name: 'Linen', parent_id: 2 },
      { id: 4, name: 'Shoes', parent_id: 1 },
      { id: 5, name: 'Kitchen' },
    ];
    const ids = (list) => list.map((category) => category.id);

    assert.deepEqual(ids(parentChoices(categories, 1)), [5]);
    assert.deepEqual(ids(parentChoices(categories, 2)), [1, 4, 5]);
    assert.deepEqual(ids(parentChoices(categories, 3)), [1, 2, 4, 5]);
    assert.deepEqual(ids(parentChoices(categories, undefined)), [1, 2, 3, 4, 5]);
  });
});
