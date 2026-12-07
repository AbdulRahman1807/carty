import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { variantGrid, variantAfterChoice, optionValues } = await import('../src/lib/productVariants.ts');

const variant = (name, stock = 5, extra = {}) => ({ id: name, name, sku: name, price: '100.00', stock, ...extra });
const jacket = [variant('Black / M'), variant('Black / L'), variant('Navy / M'), variant('Navy / L', 0)];

describe('Reading a variant name as choices', () => {
  it('splits on " / " and trims', () => {
    assert.deepEqual(optionValues('Black / M'), ['Black', 'M']);
    assert.deepEqual(optionValues('  3/4 sleeve  /  M '), ['3/4 sleeve', 'M']);
    assert.deepEqual(optionValues('Medium'), ['Medium']);
    assert.deepEqual(optionValues(undefined), ['']);
  });
});

describe('The picker rows for a product chosen by two options', () => {
  it('lists each colour and each size once, in the order they come', () => {
    const grid = variantGrid(jacket, ['Colour', 'Size']);
    assert.deepEqual(grid.names, ['Colour', 'Size']);
    assert.deepEqual(grid.rows, [['Black', 'Navy'], ['M', 'L']]);
    assert.equal(grid.find('navy', 'l').name, 'Navy / L');
    assert.equal(grid.find('Red', 'M'), undefined);
  });

  it('gives no rows without exactly two option names', () => {
    assert.equal(variantGrid(jacket, undefined), null);
    assert.equal(variantGrid(jacket, []), null);
    assert.equal(variantGrid(jacket, ['Colour']), null);
    assert.equal(variantGrid(jacket, ['Colour', 'Size', 'Fit']), null);
  });

  it('gives no rows when a size is not named by two choices', () => {
    assert.equal(variantGrid([variant('Black / M'), variant('Navy')], ['Colour', 'Size']), null);
    assert.equal(variantGrid([variant('Black / M'), variant('Navy / ')], ['Colour', 'Size']), null);
  });

  it('gives no rows when two sizes make the same choice', () => {
    assert.equal(variantGrid([variant('Black / M'), variant('black / m')], ['Colour', 'Size']), null);
  });

  it('ignores a switched-off size, and needs at least two sizes left', () => {
    const withOff = [...jacket, variant('Odd name', 5, { is_active: false })];
    assert.deepEqual(variantGrid(withOff, ['Colour', 'Size']).rows, [['Black', 'Navy'], ['M', 'L']]);
    assert.equal(variantGrid([variant('Black / M')], ['Colour', 'Size']), null);
  });
});

describe('Moving between sizes by clicking a choice', () => {
  const grid = variantGrid(jacket, ['Colour', 'Size']);
  const at = (name) => jacket.find((v) => v.name === name);

  it('keeps the size when the new colour has it in stock', () => {
    assert.equal(variantAfterChoice(grid, 0, 'Navy', at('Black / M')).name, 'Navy / M');
  });

  it('moves to another size of the colour when the kept one is sold out', () => {
    assert.equal(variantAfterChoice(grid, 0, 'Navy', at('Black / L')).name, 'Navy / M');
  });

  it('changing the size keeps the colour', () => {
    assert.equal(variantAfterChoice(grid, 1, 'L', at('Black / M')).name, 'Black / L');
  });

  it('a size click takes the exact pair even when it is sold out, so it can be followed', () => {
    const grid2 = variantGrid([variant('Navy / M'), variant('Navy / L', 0), variant('Black / L')], ['Colour', 'Size']);
    assert.equal(variantAfterChoice(grid2, 1, 'L', grid2.find('Navy', 'M')).name, 'Navy / L');
    // A colour click still moves to something in stock.
    assert.equal(variantAfterChoice(grid2, 0, 'Navy', grid2.find('Black', 'L')).name, 'Navy / M');
  });

  it('has nowhere to go for a colour with nothing in stock', () => {
    const soldOut = variantGrid([variant('Black / M'), variant('Red / M', 0), variant('Red / L', 0)], ['Colour', 'Size']);
    assert.equal(variantAfterChoice(soldOut, 0, 'Red', soldOut.find('Black', 'M')), null);
  });
});
