// What shoppers download: admin code stays out of storefront pages (checked on the real build
// by `npm run check:bundle` in CI), and the chat panel loads only when the chat is opened.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

describe('BUNDLE-01 — storefront downloads', () => {
  it('the chat panel is loaded on demand, prefetched when the shopper reaches for the button', () => {
    const widget = read('src/components/chat/ChatWidget.tsx');
    assert.match(widget, /const ChatPanel = lazy\(/);
    assert.match(widget, /<Suspense fallback=\{<ChatPanelLoading \/>\}>/);
    assert.match(widget, /onIntent=\{\(\) => void loadChatPanel\(\)\}/);
    assert.doesNotMatch(widget, /import \{ ChatPanel \} from/);
    assert.match(read('src/components/chat/ChatLauncher.tsx'), /onPointerEnter=\{onIntent\}\s+onFocus=\{onIntent\}/);
  });

  it('admin pages are their own routes, under their own layout', () => {
    const routes = read('src/routes.ts');
    assert.match(routes, /layout\('routes\/layouts\/admin\.tsx', \[/);
    assert.doesNotMatch(read('src/routes/layouts/storefront.tsx'), /pages\/admin/);
  });

  it('CI fails the build when a storefront page loads admin code or outgrows its budget', () => {
    const ci = read('../.github/workflows/ci.yml');
    assert.match(ci, /npm run check:bundle/);
    const check = read('scripts/check-bundle.mjs');
    assert.match(check, /const STOREFRONT_BUDGET_KB = 232;/);
    assert.match(check, /DataGrid/);
  });
});
