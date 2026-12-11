// The admin product form's rules that need no screen (src/lib/productDraft.ts): what makes a
// product valid to save, which tab a problem is on, and what is sent to the API.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { validateDraft, draftToSave, productPayload, optionPreview, draftFromProduct, MAX_SPECIFICATIONS } =
  await import('../src/lib/productDraft.ts');

const variant = (overrides = {}) => ({ name: 'M', price: '499', mrp: '', sku: 'TEE-M', stock: 5, ...overrides });
const draft = (overrides = {}) => ({
  id: 7, name: 'Cotton Tee', slug: 'cotton-tee', status: 'active', description: '', category_id: 3,
  images: [], variants: [variant()], option_names: [], product_attributes: [], ...overrides,
});

describe('validateDraft', () => {
  it('has no errors for a complete product', () => {
    assert.deepEqual(validateDraft(draft()).errors, {});
  });

  it('keys each problem by its field path, first problem only, and points at its tab', () => {
    const { errors, firstTab } = validateDraft(draft({ variants: [variant({ price: '', sku: '' })] }));
    assert.equal(errors['variants.0.price'], 'Price is required');
    assert.equal(errors['variants.0.sku'], 'SKU is required');
    assert.equal(firstTab, 'variants');
  });

  it('refuses a price above the MRP and two variants with one SKU', () => {
    const { errors } = validateDraft(draft({ variants: [variant({ price: '600', mrp: '500' }), variant({ name: 'L' })] }));
    assert.equal(errors['variants.0.price'], "The price can't be more than the MRP");
    assert.equal(errors['variants.1.sku'], 'Another variant already uses this SKU');
  });

  it('needs a category and a variant unless the product is a draft', () => {
    const active = validateDraft(draft({ category_id: undefined, variants: [] }));
    assert.equal(active.errors.category_id, 'Category is required');
    assert.equal(active.errors.variants, 'Add at least one variant, or save as a draft');
    assert.equal(active.firstTab, 'details');
    assert.deepEqual(validateDraft(draft({ status: 'draft', category_id: undefined, variants: [] })).errors, {});
  });

  it('wants both option names or neither, and each variant named by its two choices', () => {
    assert.equal(validateDraft(draft({ option_names: ['Colour', ''] })).errors.option_names, 'Name both options, or leave both empty');
    const { errors } = validateDraft(draft({
      option_names: ['Colour', 'Size'],
      variants: [variant({ name: 'Black / M' }), variant({ name: 'black / m', sku: 'TEE-2' }), variant({ name: 'Navy', sku: 'TEE-3' })],
    }));
    assert.equal(errors['variants.1.name'], 'Another variant is the same choice');
    assert.equal(errors['variants.2.name'], 'Name it like <Colour> / <Size>');
  });

  it('checks the specifications that are shown, on the specifications tab', () => {
    const { errors, firstTab } = validateDraft(draft({
      product_attributes: [{ key: 'Material', value: 'Cotton' }, { key: ' material ', value: 'Linen' }, { id: 4, key: '', value: '', _destroy: true }],
    }));
    assert.deepEqual(errors, { 'specs.1.key': 'This name is already listed' });
    assert.equal(firstTab, 'specs');

    const tooMany = Array.from({ length: MAX_SPECIFICATIONS + 1 }, (_, i) => ({ key: `K${i}`, value: 'v' }));
    assert.equal(validateDraft(draft({ product_attributes: tooMany })).errors.specs, `At most ${MAX_SPECIFICATIONS} specifications`);
  });
});

describe('draftToSave', () => {
  it('drops variant rows left empty when saving as a draft, and keeps them otherwise', () => {
    const rows = [variant(), { price: '', mrp: '', sku: '', stock: '' }];
    assert.equal(draftToSave(draft({ variants: rows }), 'draft').variants.length, 1);
    assert.equal(draftToSave(draft({ variants: rows })).variants.length, 2);
    assert.equal(draftToSave(draft(), 'draft').status, 'draft');
  });
});

describe('productPayload', () => {
  it('sends variants with an empty stock as 0 and the MRP even when cleared', () => {
    const payload = productPayload(draft({ variants: [variant({ stock: '', mrp: ' ' , id: 2 })] }), [], []);
    assert.deepEqual(payload.variants_attributes, [{ id: 2, name: 'M', sku: 'TEE-M', price: '499', mrp: '', stock: 0, _destroy: false }]);
    assert.equal(payload.id, 7);
  });

  it('sends the stock each saved variant had when the form opened, so the server keeps sales made since', () => {
    const opened = draftFromProduct(draft({ variants: [variant({ id: 2, stock: 10 }), variant({ sku: 'NEW-1', stock: 4 })] }));
    opened.variants[0].stock = 15;
    const [saved, added] = productPayload(opened, [], []).variants_attributes;
    assert.equal(saved.stock, 15);
    assert.equal(saved.stock_was, 10);
    assert.equal(added.stock, 4);
    assert.equal('stock_was' in added, false);
  });

  it('sends the photo changes and the order of the saved photos', () => {
    const file = { name: 'new.jpg' };
    const payload = productPayload(draft({ images: [{ id: 9, url: 'a' }, { url: 'blob:b' }, { id: 4, url: 'c' }] }), [file], [5]);
    assert.deepEqual(payload.images, [file]);
    assert.deepEqual(payload.delete_image_ids, [5]);
    assert.deepEqual(payload.image_order_ids, [9, 4]);
    assert.equal(productPayload(draft(), [], []).images, undefined);
  });

  it('sends saved or filled specifications only, trimmed, and option names without blanks', () => {
    const payload = productPayload(draft({
      option_names: [' Colour ', ''],
      product_attributes: [{ key: ' Material ', value: 'Cotton ' }, { key: '', value: '' }, { key: 'Fit', value: 'Slim', _destroy: true }, { id: 3, key: 'Old', value: 'x', _destroy: true }],
    }), [], []);
    assert.deepEqual(payload.product_attributes_attributes, [
      { id: undefined, key: 'Material', value: 'Cotton', _destroy: false },
      { id: 3, key: 'Old', value: 'x', _destroy: true },
    ]);
    assert.equal(payload.product_attributes, undefined);
    assert.deepEqual(payload.option_names, ['Colour']);
  });
});

describe('optionPreview and draftFromProduct', () => {
  it('lists the choices shoppers will be offered, read from the variant names', () => {
    const preview = optionPreview(draft({
      option_names: ['Colour', 'Size'],
      variants: [variant({ name: 'Black / M' }), variant({ name: 'Navy / M' }), variant({ name: 'Black / L', _destroy: true })],
    }));
    assert.equal(preview, 'Colour: Black, Navy · Size: M');
    assert.equal(optionPreview(draft()), '');
  });

  it('turns image URLs into image items', () => {
    assert.deepEqual(draftFromProduct(draft({ images: ['a.jpg', { id: 1, url: 'b.jpg' }] })).images, [{ url: 'a.jpg' }, { id: 1, url: 'b.jpg' }]);
  });
});
