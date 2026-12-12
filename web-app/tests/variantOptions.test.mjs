// The product form's options (Size, Colour) and the variants made from their values
// (src/lib/variantOptions.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { optionList, addValue, renameValue, removeValue, removeOption, missingCombinations, addCombination, valueProblem, fitsOptions, asksForName } =
  await import('../src/lib/variantOptions.ts');
const { validateDraft, draftFromProduct, productPayload } = await import('../src/lib/productDraft.ts');
const { listHeading } = await import('../src/lib/productVariants.ts');

const saved = (id, name, stock = 5) => ({ id, name, price: '499', mrp: '599', sku: `SKU-${id}`, stock, stock_was: stock });
const blank = () => ({ price: '', mrp: '', sku: '', stock: '' });
const names = (variants) => variants.filter((v) => !v._destroy).map((v) => v.name);
const grid = () => [saved(1, 'S / Black'), saved(2, 'S / White'), saved(3, 'M / Black'), saved(4, 'M / White')];

describe('optionList', () => {
  it('reads each option’s values from the variant names, once each, in the order listed', () => {
    assert.deepEqual(optionList(grid(), ['Size', 'Colour']), [{ slot: 0, name: 'Size', values: ['S', 'M'] }, { slot: 1, name: 'Colour', values: ['Black', 'White'] }]);
  });

  it('leaves removed variants, unnamed ones and names that don’t fit out', () => {
    const variants = [{ ...saved(1, 'S'), _destroy: true }, saved(2, 'Default'), blank(), saved(3, 'a / b / c'), saved(4, 'M')];

    assert.deepEqual(optionList(variants, ['Size'])[0].values, ['M']);
  });

  it('reads names that are still waiting for the second option as the first one’s values', () => {
    assert.deepEqual(optionList([saved(1, 'S'), saved(2, 'M')], ['Size', 'Colour']).map((option) => option.values), [['S', 'M'], []]);
  });
});

describe('addValue', () => {
  it('names the variant there is after the first value, keeping its stock and SKU', () => {
    assert.deepEqual(addValue([saved(1, 'Default', 7)], 1, 0, 'S'), [{ ...saved(1, 'Default', 7), name: 'S' }]);
    assert.deepEqual(names(addValue([blank()], 1, 0, 'S')), ['S']);
  });

  it('adds a variant for a new value, priced like the first, with its own stock and SKU to fill in', () => {
    const next = addValue([saved(1, 'S')], 1, 0, ' M ');

    assert.deepEqual(next[1], { name: 'M', price: '499', mrp: '599', sku: '', stock: '' });
  });

  it('gives every variant the first value of a second option, adding none', () => {
    const next = addValue([saved(1, 'S'), saved(2, 'M')], 2, 1, 'Black');

    assert.deepEqual(next.map((v) => [v.id, v.name]), [[1, 'S / Black'], [2, 'M / Black']]);
  });

  it('adds only the new combinations', () => {
    assert.deepEqual(names(addValue(grid(), 2, 0, 'L')), ['S / Black', 'S / White', 'M / Black', 'M / White', 'L / Black', 'L / White']);
    assert.deepEqual(names(addValue(grid(), 2, 1, 'Red')), ['S / Black', 'S / White', 'M / Black', 'M / White', 'S / Red', 'M / Red']);
  });

  it('brings back a removed variant rather than making another with a new SKU', () => {
    const removed = removeValue(grid(), 2, 0, 'M');
    const back = addValue(removed, 2, 0, 'm');

    assert.deepEqual(back.map((v) => [v.id, v.name, v._destroy ?? false]),
      [[1, 'S / Black', false], [2, 'S / White', false], [3, 'M / Black', false], [4, 'M / White', false]]);
  });

  it('does nothing for a value that is already there', () => {
    assert.deepEqual(addValue(grid(), 2, 0, ' s '), grid());
    // Nor does it bring back the combination that isn't sold.
    assert.deepEqual(addValue(grid().slice(0, 3), 2, 0, 'M'), grid().slice(0, 3));
  });
});

describe('valueProblem', () => {
  it('refuses a value holding the separator, and one already listed', () => {
    assert.equal(valueProblem(['S'], 'S / M'), 'A value can’t contain " / "');
    assert.equal(valueProblem(['S'], ' s '), 's is already listed');
    assert.equal(valueProblem(['S'], '1/2 inch'), null);
    // At either end it would still run into the separator the names are joined with.
    assert.equal(valueProblem(['S'], 'M /'), 'A value can’t contain " / "');
    assert.equal(valueProblem(['S'], '/ M'), 'A value can’t contain " / "');
  });
});

describe('renameValue', () => {
  it('renames it on every variant, which stay the same variants', () => {
    const next = renameValue(grid(), 2, 1, 'Black', 'Jet black');

    assert.deepEqual(next.map((v) => [v.id, v.name, v.sku, v.stock]),
      [[1, 'S / Jet black', 'SKU-1', 5], [2, 'S / White', 'SKU-2', 5], [3, 'M / Jet black', 'SKU-3', 5], [4, 'M / White', 'SKU-4', 5]]);
  });

  it('can change only the capitals', () => {
    assert.deepEqual(names(renameValue([saved(1, 's')], 1, 0, 's', 'S')), ['S']);
  });
});

describe('removeValue', () => {
  it('marks saved variants of the value for removal and drops new ones', () => {
    const next = removeValue([...grid(), { name: 'L / Black', ...blank() }, { name: 'L / White', ...blank() }], 2, 1, 'White');

    assert.deepEqual(names(next), ['S / Black', 'M / Black', 'L / Black']);
    assert.deepEqual(next.filter((v) => v._destroy).map((v) => v.id), [2, 4]);
  });
});

describe('removing an option’s only value', () => {
  it('takes it off the names and keeps the variants, with their stock and SKUs', () => {
    assert.deepEqual(removeValue([saved(1, 'S')], 1, 0, 'S'), [{ ...saved(1, 'S'), name: 'Default' }]);
    assert.deepEqual(removeValue([saved(1, 'S / Black'), saved(2, 'M / Black')], 2, 1, 'Black'), [saved(1, 'S'), saved(2, 'M')]);
    assert.deepEqual(removeValue([saved(1, 'S'), saved(2, 'M')].slice(0, 1), 2, 0, 'S').map((v) => v.name), ['Default']);
  });

  it('refuses where the second option’s values would slide into the first', () => {
    const variants = [saved(1, 'S / Black'), saved(2, 'S / White')];

    assert.deepEqual(removeValue(variants, 2, 0, 'S'), variants);
  });
});

describe('asksForName', () => {
  it('asks for none where options write the name, or for a lone new variant', () => {
    assert.equal(asksForName(saved(1, 'S / Black'), ['Size', 'Colour'], 4), false);
    assert.equal(asksForName(saved(1, 'S'), ['Size', 'Colour'], 4), false);
    assert.equal(asksForName(blank(), ['', ''], 1), false);
  });

  it('asks for a saved or one of several free names, and one the options can’t read', () => {
    assert.equal(asksForName(saved(1, 'Medium'), [], 1), true);
    assert.equal(asksForName(blank(), [], 2), true);
    assert.equal(asksForName(saved(1, 'a / b'), ['Size', ''], 1), true);
  });
});

describe('an option with no values', () => {
  const tee = (option_names, variants) => ({ name: 'Cotton Tee', status: 'active', category_id: 3, images: [], option_names, variants });

  it('is what’s wrong, not every variant’s name', () => {
    assert.deepEqual(validateDraft(tee(['Size', 'Colour'], [saved(1, 'S'), saved(2, 'M')])).errors,
      { option_names: 'Add a value to Colour, or remove it' });
    assert.deepEqual(validateDraft(tee(['Size', ''], [{ ...saved(1, ''), name: '' }])).errors,
      { option_names: 'Add a value to Size, or remove it' });
  });
});

describe('removeOption', () => {
  it('takes the option’s only value out of the names, keeping the variants', () => {
    const variants = [saved(1, 'S / Black'), saved(2, 'M / Black')];

    assert.deepEqual(removeOption(['Size', 'Colour'], variants, 1), { optionNames: ['Size', ''], variants: [saved(1, 'S'), saved(2, 'M')] });
    assert.deepEqual(removeOption(['Size', 'Colour'], [saved(1, 'S / Black'), saved(2, 'S / White')], 0),
      { optionNames: ['Colour', ''], variants: [saved(1, 'Black'), saved(2, 'White')] });
  });

  it('leaves a single variant unnamed when its only option goes', () => {
    assert.deepEqual(removeOption(['Size', ''], [saved(1, 'S')], 0), { optionNames: ['', ''], variants: [{ ...saved(1, 'S'), name: 'Default' }] });
  });
});

describe('combinations not sold', () => {
  it('lists the pairs no variant has, and adds one back', () => {
    const sparse = grid().slice(0, 3);

    assert.deepEqual(missingCombinations(sparse, ['Size', 'Colour']), ['M / White']);
    assert.deepEqual(names(addCombination(sparse, 'M / White')), ['S / Black', 'S / White', 'M / Black', 'M / White']);
  });

  it('lists none for one option, or while names don’t fit', () => {
    assert.deepEqual(missingCombinations([saved(1, 'S')], ['Size', '']), []);
    assert.deepEqual(missingCombinations([saved(1, 'S'), saved(2, 'M / Black')], ['Size', 'Colour']), []);
  });
});

describe('fitsOptions', () => {
  it('is whether a name is one value for each named option', () => {
    assert.equal(fitsOptions('S / Black', ['Size', 'Colour']), true);
    assert.equal(fitsOptions('S', ['Size', '']), true);
    assert.equal(fitsOptions('S', ['Size', 'Colour']), false);
    assert.equal(fitsOptions('Default', ['Size', '']), false);
  });
});

describe('the shop’s single list of choices', () => {
  it('is headed by the option’s name when there is one', () => {
    assert.equal(listHeading(['Size']), 'Size');
    assert.equal(listHeading([]), 'Options');
    assert.equal(listHeading(undefined), 'Options');
    assert.equal(listHeading(['Size', 'Colour']), 'Options');
  });
});

describe('a product saved as it was opened', () => {
  const product = (option_names, variants) => ({
    id: 7, name: 'Cotton Tee', slug: 'cotton-tee', status: 'active', category_id: 3, images: [], option_names, variants, product_attributes: [],
  });
  const shapes = {
    'free names': product([], [saved(1, 'Medium'), saved(2, 'Default'), saved(3, 'Old / style / name')]),
    'a full grid': product(['Size', 'Colour'], grid()),
    'a grid with a gap': product(['Size', 'Colour'], grid().slice(0, 3)),
    'one option': product(['Size'], [saved(1, 'S'), saved(2, 'M')]),
  };

  for (const [shape, original] of Object.entries(shapes)) {
    it(`sends the same variants: ${shape}`, () => {
      const draft = draftFromProduct(original);

      assert.deepEqual(validateDraft(draft).errors, {});
      assert.deepEqual(productPayload(draft, [], []).variants_attributes,
        original.variants.map((v) => ({ ...v, _destroy: false })));
    });
  }
});
