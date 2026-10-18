import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

describe('Design System UI Primitives', () => {
  it('exports all UI primitives from central barrel index.ts', async () => {
    const UI = await import('../src/components/ui/index.ts');

    assert.ok(UI.Button, 'Button should be exported');
    assert.ok(UI.IconButton, 'IconButton should be exported');
    assert.ok(UI.Input, 'Input should be exported');
    assert.ok(UI.Select, 'Select should be exported');
    assert.ok(UI.Checkbox, 'Checkbox should be exported');
    assert.ok(UI.Radio, 'Radio should be exported');
    assert.ok(UI.RadioGroup, 'RadioGroup should be exported');
    assert.ok(UI.Badge, 'Badge should be exported');
    assert.ok(UI.Card, 'Card should be exported');
    assert.ok(UI.CardHeader, 'CardHeader should be exported');
    assert.ok(UI.CardTitle, 'CardTitle should be exported');
    assert.ok(UI.CardDescription, 'CardDescription should be exported');
    assert.ok(UI.CardContent, 'CardContent should be exported');
    assert.ok(UI.CardFooter, 'CardFooter should be exported');
    assert.ok(UI.Modal, 'Modal should be exported');
    assert.ok(UI.Toast, 'Toast should be exported');
    assert.ok(UI.Spinner, 'Spinner should be exported');
    assert.ok(UI.Skeleton, 'Skeleton should be exported');
    assert.ok(UI.EmptyState, 'EmptyState should be exported');
    assert.ok(UI.ErrorState, 'ErrorState should be exported');
    assert.ok(UI.Price, 'Price should be exported');
    assert.ok(UI.formatCurrency, 'formatCurrency should be exported');
  });

  it('formatCurrency correctly formats INR amounts and handles invalid values safely', async () => {
    const { formatCurrency } = await import('../src/components/ui/Price.tsx');

    // Numbers
    const price1 = formatCurrency(49.99);
    assert.match(price1, /49\.99/);
    assert.match(price1, /₹/);

    // Integer amounts
    const price2 = formatCurrency(100);
    assert.match(price2, /100/);

    // String input
    const price3 = formatCurrency('1499.50');
    assert.match(price3, /1,499\.5/);

    // Invalid or zero input
    const price4 = formatCurrency('invalid');
    assert.match(price4, /0\.00/);
  });

  it('Card subcomponents are valid functions', async () => {
    const { Card, CardHeader, CardTitle, CardContent, CardFooter } = await import('../src/components/ui/Card.tsx');

    assert.equal(typeof Card, 'object'); // forwardRef returns object with $$typeof
    assert.equal(typeof CardHeader, 'function');
    assert.equal(typeof CardTitle, 'function');
    assert.equal(typeof CardContent, 'function');
    assert.equal(typeof CardFooter, 'function');
  });

  it('Skeleton exports pre-built domain loaders', async () => {
    const {
      Skeleton,
      ProductCardSkeleton,
      ProductDetailSkeleton,
      OrderRowSkeleton,
      TableRowSkeleton,
      CartItemSkeleton,
    } = await import('../src/components/ui/Skeleton.tsx');

    assert.equal(typeof Skeleton, 'function');
    assert.equal(typeof ProductCardSkeleton, 'function');
    assert.equal(typeof ProductDetailSkeleton, 'function');
    assert.equal(typeof OrderRowSkeleton, 'function');
    assert.equal(typeof TableRowSkeleton, 'function');
    assert.equal(typeof CartItemSkeleton, 'function');
  });
});
