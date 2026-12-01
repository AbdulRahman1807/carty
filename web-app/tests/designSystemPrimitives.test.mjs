import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

describe('Design System UI Primitives', () => {
  it('the UI kit is the components the app uses, imported directly (no barrel, no unused pieces)', async () => {
    for (const name of ['Button', 'Input', 'Badge', 'Card', 'Modal', 'Spinner', 'Skeleton', 'ErrorState', 'ConfirmDialog']) {
      const mod = await import(`../src/components/ui/${name}.tsx`);
      assert.ok(mod.default, `${name} should have a default export`);
    }
    for (const removed of ['index.ts', 'Checkbox.tsx', 'Radio.tsx', 'Select.tsx', 'IconButton.tsx', 'Toast.tsx', 'EmptyState.tsx', 'Price.tsx']) {
      assert.equal(fs.existsSync(path.resolve('src/components/ui', removed)), false, `${removed} was unused and removed`);
    }
  });

  it('a heading on a dark banner says text-white (index.css makes every heading dark grey)', () => {
    const tsxFiles = (dir) => fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
      const full = path.join(dir, entry.name);
      return entry.isDirectory() ? tsxFiles(full) : entry.name.endsWith('.tsx') ? [full] : [];
    });
    let checked = 0;
    for (const file of tsxFiles('src')) {
      const source = read(file);
      if (!source.includes('from-neutral-900 via-primary-950')) continue;
      for (const [heading] of source.matchAll(/<h1\b[^>]*>/g)) {
        checked += 1;
        assert.match(heading, /text-white/, `${file}: ${heading}`);
      }
    }
    assert.ok(checked >= 6, 'the dark banners were found');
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
