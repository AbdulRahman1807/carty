// How a product's specifications split between the store's fields and the rest
// (src/lib/specFields.ts), and what the product form sends for them.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { adoptSpecs, specSections, setFieldValue, specText, storedValue } = await import('../src/lib/specFields.ts');
const { validateDraft, productPayload } = await import('../src/lib/productDraft.ts');

const field = (id, label, kind = 'text', extra = {}) => ({ id, label, kind, choices: [], unit: null, ...extra });
const material = field(1, 'Material', 'pick_list', { choices: ['Cotton', 'Linen'] });
const height = field(2, 'Heel height', 'number', { unit: 'cm' });
const care = field(3, 'Care');

const linked = (id, f, value) => ({ id, key: f.label, value, product_field_id: f.id });
const plain = (id, key, value) => ({ id, key, value, product_field_id: null });
const draft = (product_attributes) => ({
  id: 7, name: 'Cotton Tee', slug: 'cotton-tee', status: 'draft', images: [], variants: [], option_names: [], product_attributes,
});

describe('storedValue', () => {
  it('matches the server: a choice in its spelling, digits for a number, any text', () => {
    assert.equal(storedValue(material, ' linen '), 'Linen');
    assert.equal(storedValue(material, 'Silk'), null);
    assert.equal(storedValue(height, '7.5'), '7.5');
    assert.equal(storedValue(height, '7 cm'), null);
    assert.equal(storedValue(care, ' Hand  wash '), 'Hand wash');
  });
});

describe('specSections', () => {
  const rows = [plain(10, 'Made in', 'Sheffield'), linked(11, height, '7'), linked(12, field(9, 'Sleeve'), 'Full'), { id: 13, key: 'Old', value: 'x', _destroy: true }];

  it('splits into the fields of the category, other specifications and values no longer used', () => {
    const sections = specSections(rows, [material, height], rows);

    assert.deepEqual(sections.fields.map((entry) => [entry.field.label, entry.index]), [['Material', null], ['Heel height', 1]]);
    assert.deepEqual(sections.other, [0]);
    assert.deepEqual(sections.unused, [2]);
    assert.deepEqual(sections.hints, {});
  });

  it('shows a saved specification named like a field in the field, when it fits', () => {
    const saved = [plain(10, ' material', 'cotton')];
    const sections = specSections(saved, [material], saved);

    assert.deepEqual(sections.fields.map((entry) => entry.index), [0]);
    assert.deepEqual(sections.other, []);
  });

  it('keeps one that doesn’t fit with the other specifications, says why and holds the field back', () => {
    const saved = [plain(10, 'Material', 'Silk')];
    const sections = specSections(saved, [material], saved);

    assert.deepEqual(sections.fields, []);
    assert.deepEqual(sections.other, [0]);
    assert.equal(sections.hints[0], 'Material must be one of: Cotton, Linen. Change the Material field’s choices, or remove this to pick one.');
  });

  it('says a number is wanted for a number field', () => {
    const saved = [plain(10, 'Heel height', 'tall')];

    assert.match(specSections(saved, [height], saved).hints[0], /^Heel height must be a number, without the unit\./);
  });

  it('gives the field back once that one is removed', () => {
    const saved = [plain(10, 'Material', 'Silk')];
    const sections = specSections([{ ...saved[0], _destroy: true }], [material], saved);

    assert.deepEqual(sections.fields.map((entry) => entry.index), [null]);
  });

  it('does not move a row being typed into a field', () => {
    const typed = [{ key: 'Care', value: '' }];
    const sections = specSections(typed, [care], []);

    assert.deepEqual(sections.other, [0]);
    assert.deepEqual(sections.fields.map((entry) => entry.index), [null]);
  });

  it('does not move a saved row renamed to a field’s name while the form is open', () => {
    const saved = [plain(10, 'Fabric', 'cotton')];
    const sections = specSections([plain(10, 'Material', 'cotton')], [material], saved);

    assert.deepEqual(sections.other, [0]);
  });

  it('leaves the second of two same-named rows where it is', () => {
    const saved = [plain(10, 'Care', 'Hand wash'), plain(11, 'care', 'Dry clean')];
    const sections = specSections(saved, [care], saved);

    assert.deepEqual([sections.fields[0].index, sections.other], [0, [1]]);
  });
});

describe('setFieldValue', () => {
  it('adds a row under the field’s name, changes it, and drops it again when emptied', () => {
    const added = setFieldValue([], care, 'Hand wash');
    assert.deepEqual(added, [{ key: 'Care', value: 'Hand wash', product_field_id: 3 }]);
    assert.equal(setFieldValue(added, care, 'Dry clean')[0].value, 'Dry clean');
    assert.deepEqual(setFieldValue(added, care, ''), []);
  });

  it('marks a saved row for removal when emptied, and keeps it when typed into again', () => {
    const removed = setFieldValue([linked(5, care, 'x')], care, '');
    assert.deepEqual(removed, [{ id: 5, key: 'Care', value: '', product_field_id: 3, _destroy: true }]);
    assert.deepEqual(setFieldValue(removed, care, 'y'), [{ id: 5, key: 'Care', value: 'y', product_field_id: 3, _destroy: false }]);
  });
});

describe('adoptSpecs', () => {
  it('links the fitting saved row, in the choice’s spelling', () => {
    const saved = [plain(10, 'material', 'cotton')];

    assert.deepEqual(adoptSpecs(saved, [material], saved), [{ id: 10, key: 'material', value: 'Cotton', product_field_id: 1 }]);
  });

  it('adds no second value to a field that has one', () => {
    const saved = [linked(1, care, 'Hand wash'), plain(2, 'care', 'Dry clean')];

    assert.equal(adoptSpecs(saved, [care], saved)[1].product_field_id, null);
  });

  it('leaves a row changed, before the fields arrived, into something the field can’t take', () => {
    const saved = [plain(10, 'material', 'cotton')];

    assert.equal(adoptSpecs([plain(10, 'material', 'Silk')], [material], saved)[0].product_field_id, null);
    assert.equal(adoptSpecs([plain(10, 'fabric', 'cotton')], [material], saved)[0].product_field_id, null);
    assert.equal(adoptSpecs([plain(10, 'material', 'linen')], [material], saved)[0].value, 'Linen');
  });

  it('keeps what was typed over the saved value', () => {
    const saved = [plain(10, 'Care', 'x')];
    const edited = setFieldValue(adoptSpecs(saved, [care], saved), care, 'Cold wash');

    assert.equal(adoptSpecs(edited, [care], saved)[0].value, 'Cold wash');
  });
});

describe('the product form', () => {
  it('sends a field value without its name, and other specifications as before', () => {
    const payload = productPayload(draft([linked(5, care, ' Hand wash '), { key: 'Care', value: 'x', product_field_id: 3, _destroy: false }, plain(6, 'Made in', 'UK'), { key: 'Fit', value: 'Slim' }]), [], []);

    assert.deepEqual(payload.product_attributes_attributes, [
      { id: 5, value: 'Hand wash', product_field_id: 3, _destroy: false },
      { id: undefined, value: 'x', product_field_id: 3, _destroy: false },
      { id: 6, key: 'Made in', value: 'UK', _destroy: false },
      { id: undefined, key: 'Fit', value: 'Slim', _destroy: false },
    ]);
  });

  it('refuses a number with its unit typed in', () => {
    const { errors, firstTab } = validateDraft(draft([plain(1, 'Made in', 'UK'), linked(2, height, '7 cm')]), [height]);

    assert.deepEqual(errors, { 'specs.1.value': 'Enter a number, without the unit' });
    assert.equal(firstTab, 'specs');
    assert.deepEqual(validateDraft(draft([linked(2, height, '7')]), [height]).errors, {});
  });
});

describe('specText', () => {
  it('adds a number’s unit for the product page', () => {
    assert.equal(specText({ value: '7', unit: 'cm' }), '7 cm');
    assert.equal(specText({ value: 'Cotton', unit: null }), 'Cotton');
    assert.equal(specText({ value: 'Cotton' }), 'Cotton');
  });
});
