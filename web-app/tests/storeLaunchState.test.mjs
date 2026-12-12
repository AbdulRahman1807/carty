// A store opens to the public only when published: until then shoppers get a "coming soon" page
// (503) and the store team can still sign in and preview it. Also: no made-up claims on the
// sign-in, register and footer.
import { describe, it, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { openWhileClosed } = await import('../src/lib/storeAccess.ts');
const { closedStorefront } = await import('../src/lib/site.ts');
const { loadRootData } = await import('../src/lib/rootData.server.ts');

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

const BRANDING = {
  organization: { id: 1, name: 'Acme', slug: 'acme', status: 'draft' },
  storefront_config: { store_name: 'Acme', tagline: 'Handmade linen', colors: { primary: '#ff0055' } },
};

describe('LAUNCH-01 — pages open while the store is closed', () => {
  it('sign-in, password and invitation pages and the admin stay open', () => {
    for (const p of ['/login', '/forgot-password', '/reset-password/abc', '/accept-invite/xyz', '/verify-email/t0k', '/admin', '/admin/settings', '/admin/']) {
      assert.equal(openWhileClosed(p), true, p);
    }
  });

  it('every shopper page is closed, including look-alike paths', () => {
    for (const p of ['/', '/products', '/products/linen-shirt', '/categories/shirts', '/cart', '/checkout', '/terms', '/register', '/profile', '/administrator', '/loginx']) {
      assert.equal(openWhileClosed(p), false, p);
    }
  });

  it('closedStorefront lays the shared branding over the default settings', () => {
    const storefront = closedStorefront(BRANDING);
    assert.equal(storefront.storefront_config.store_name, 'Acme');
    assert.equal(storefront.storefront_config.colors.primary, '#ff0055');
    assert.ok(Array.isArray(storefront.storefront_config.navigation), 'defaults fill in what a closed store does not share');
    assert.equal(closedStorefront(undefined), null);
    assert.equal(closedStorefront({ error: 'x' }), null);
  });
});

describe('LAUNCH-02 — the root loader for open, draft and closed stores', () => {
  const realFetch = globalThis.fetch;
  afterEach(() => { globalThis.fetch = realFetch; });

  const respond = (status, body) => { globalThis.fetch = async () => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } }); };
  const request = (p) => new Request(`https://shop.example.com${p}`);
  const thrown = async (promise) => {
    try { await promise; } catch (error) { return error; }
    assert.fail('expected the loader to throw');
  };

  it('a published store loads normally', async () => {
    respond(200, { data: { ...BRANDING, organization: { ...BRANDING.organization, status: 'published' } } });
    const result = await loadRootData(request('/'), new URL('/', 'https://shop.example.com'));
    assert.equal(result.draft, false);
    assert.equal(result.closed, false);
  });

  it('the store team sees a draft store (marked draft, so it is never indexed)', async () => {
    respond(200, { data: BRANDING });
    const result = await loadRootData(request('/products'), new URL('/products', 'https://shop.example.com'));
    assert.equal(result.draft, true);
    assert.equal(result.closed, false);
  });

  it('the public gets "coming soon" with 503 and Retry-After on shopper pages of a draft store', async () => {
    respond(403, { success: false, error: 'draft', data: BRANDING });
    const error = await thrown(loadRootData(request('/products/linen-shirt'), new URL('/products/linen-shirt', 'https://shop.example.com')));
    assert.equal(error.init.status, 503);
    assert.equal(new Headers(error.init.headers).get('Retry-After'), '3600');
    assert.equal(error.data.comingSoon.storefront_config.store_name, 'Acme');
  });

  it('the public can still reach sign-in on a draft store, with its branding', async () => {
    respond(403, { success: false, error: 'draft', data: BRANDING });
    const result = await loadRootData(request('/login'), new URL('/login', 'https://shop.example.com'));
    assert.equal(result.closed, true);
    assert.equal(result.draft, true);
    assert.equal(result.storefront.storefront_config.store_name, 'Acme');
  });

  it('judges the page by its address, not the data request the app sends for it', async () => {
    // Moving to sign-in inside the app asks for /login.data; React Router passes the page's own URL.
    respond(403, { success: false, error: 'draft', data: BRANDING });
    const result = await loadRootData(request('/login.data'), new URL('/login', 'https://shop.example.com'));
    assert.equal(result.closed, true);
  });

  it('an unreachable API is "temporarily unavailable", not "coming soon"', async () => {
    respond(500, { success: false });
    const error = await thrown(loadRootData(request('/'), new URL('/', 'https://shop.example.com')));
    assert.equal(error.init.status, 503);
    assert.equal(typeof error.data, 'string');
  });
});

describe('LAUNCH-03 — the store team is told it is looking at a preview', () => {
  it('the storefront layout shows the preview bar only to the team, and "coming soon" to the public', () => {
    const layout = read('src/routes/layouts/storefront.tsx');
    assert.match(layout, /rootData\?\.draft && !rootData\.closed && <DraftPreviewBar \/>/);
    assert.match(layout, /rootData\?\.closed && !openWhileClosed\(pathname\)/);
  });

  it('signing in or out reloads the store settings (they depend on who is signed in)', () => {
    const auth = read('src/contexts/AuthContext.tsx');
    assert.match(auth, /useRevalidator\(\)/);
    assert.ok((auth.match(/revalidate\(\)/g) ?? []).length >= 3, 'after sign-in, sign-out and a forced sign-out');
  });
});

describe('LAUNCH-04 — no made-up claims', () => {
  const STOCK_CLAIMS = /millions of shoppers|2,400\+|happy customers|trusted e-commerce destination|member-only discounts|drop in price|prices drop|trusted sellers|personali[sz]ed recommendations/i;

  it('sign-in, register, footer and the UI copy carry no invented numbers or features', () => {
    for (const file of ['src/pages/Auth/Login.tsx', 'src/pages/Auth/Register.tsx', 'src/components/auth/AuthSidePanel.tsx', 'src/components/Footer.tsx', 'src/config/ui.config.ts', 'src/contexts/storefrontDefaults.ts']) {
      assert.doesNotMatch(read(file), STOCK_CLAIMS, file);
    }
  });

  it('the footer shows only the store\'s own social accounts and has no dead links', () => {
    const footer = read('src/components/Footer.tsx');
    assert.doesNotMatch(footer, /SOCIAL\./, 'no placeholder social URLs');
    assert.doesNotMatch(footer, /to="#"/);
    assert.match(footer, /\{description && \(/, 'no description shown when the store has none');
  });

  it('free shipping is mentioned only when the store offers it, at its own threshold', () => {
    const panel = read('src/components/auth/AuthSidePanel.tsx');
    assert.match(panel, /freeShippingThreshold\(config\.policies\)/);
    assert.match(panel, /if \(freeShippingOver !== null\)/);
    assert.doesNotMatch(panel, /999/);
  });
});
