import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { checkoutSource } from './support/checkoutSources.mjs';

describe('LEGAL-01 — Legal & Consumer Policy Routes & Navigation', () => {
  it('routes.constants.ts exports all required legal and consumer policy routes', async () => {
    const { ROUTES } = await import('../src/config/routes.constants.ts');

    assert.equal(ROUTES.TERMS, '/terms');
    assert.equal(ROUTES.PRIVACY, '/privacy');
    assert.equal(ROUTES.REFUND_POLICY, '/refund-policy');
    assert.equal(ROUTES.SHIPPING_POLICY, '/shipping-policy');
    assert.equal(ROUTES.CONTACT_US, '/contact');
  });

  it('all 5 legal policy page modules export valid component functions', async () => {
    const termsModule = await import('../src/pages/legal/TermsOfService.tsx');
    const privacyModule = await import('../src/pages/legal/PrivacyPolicy.tsx');
    const refundModule = await import('../src/pages/legal/RefundPolicy.tsx');
    const shippingModule = await import('../src/pages/legal/ShippingPolicy.tsx');
    const contactModule = await import('../src/pages/legal/ContactUs.tsx');

    assert.equal(typeof termsModule.default, 'function', 'TermsOfService must export a default component function');
    assert.equal(typeof privacyModule.default, 'function', 'PrivacyPolicy must export a default component function');
    assert.equal(typeof refundModule.default, 'function', 'RefundPolicy must export a default component function');
    assert.equal(typeof shippingModule.default, 'function', 'ShippingPolicy must export a default component function');
    assert.equal(typeof contactModule.default, 'function', 'ContactUs must export a default component function');
  });

  it('routes.ts registers all 5 legal routes inside the storefront layout (MainLayout)', async () => {
    const { findRoute, readSource, STOREFRONT_LAYOUT } = await import('./support/routeTable.mjs');
    const { ROUTES } = await import('../src/config/routes.constants.ts');
    const expected = {
      [ROUTES.TERMS]: 'pages/legal/TermsOfService.tsx',
      [ROUTES.PRIVACY]: 'pages/legal/PrivacyPolicy.tsx',
      [ROUTES.REFUND_POLICY]: 'pages/legal/RefundPolicy.tsx',
      [ROUTES.SHIPPING_POLICY]: 'pages/legal/ShippingPolicy.tsx',
      [ROUTES.CONTACT_US]: 'pages/legal/ContactUs.tsx',
    };

    for (const [routePath, file] of Object.entries(expected)) {
      const route = await findRoute((candidate) => `/${candidate.path}` === routePath);
      assert.ok(route, `${routePath} must be registered`);
      assert.equal(route.file, file);
      assert.deepEqual(route.ancestors, [STOREFRONT_LAYOUT], `${routePath} must render inside the storefront layout`);
    }
    assert.match(readSource(STOREFRONT_LAYOUT), /<MainLayout>/);
  });

  it('Footer.tsx links to real legal and customer service routes without dead # placeholders', () => {
    const footerContent = fs.readFileSync(path.resolve('src/components/Footer.tsx'), 'utf-8');

    assert.match(footerContent, /<Link\s+to=\{ROUTES\.PRIVACY\}/);
    assert.match(footerContent, /<Link\s+to=\{ROUTES\.TERMS\}/);
    assert.match(footerContent, /<Link\s+to=\{ROUTES\.REFUND_POLICY\}/);
    assert.match(footerContent, /<Link\s+to=\{ROUTES\.SHIPPING_POLICY\}/);
    assert.match(footerContent, /<Link\s+to=\{ROUTES\.CONTACT_US\}/);

    // Verify no dead # links remain in customer service or legal blocks
    const customerServiceBlock = footerContent.split('Customer Service')[1]?.split('Contact Info')[0] || '';
    assert.doesNotMatch(customerServiceBlock, /<Link\s+to="#"/);

    const bottomBarBlock = footerContent.split('Bottom Bar')[1] || '';
    assert.doesNotMatch(bottomBarBlock, /<Link\s+to="#"/);
  });

  it('Register.tsx links Terms of Service and Privacy Policy to real routes', () => {
    const registerContent = fs.readFileSync(path.resolve('src/pages/Auth/Register.tsx'), 'utf-8');

    assert.match(registerContent, /<Link\s+to=\{ROUTES\.TERMS\}[^>]*>Terms of Service<\/Link>/);
    assert.match(registerContent, /<Link\s+to=\{ROUTES\.PRIVACY\}[^>]*>Privacy Policy<\/Link>/);
    assert.doesNotMatch(registerContent, /<Link\s+to="#"[^>]*>Terms of Service<\/Link>/);
    assert.doesNotMatch(registerContent, /<Link\s+to="#"[^>]*>Privacy Policy<\/Link>/);
  });

  it('the checkout includes material disclosures and links to Terms, Privacy, Shipping, and Refund policies before order placement', () => {
    const checkoutContent = checkoutSource();

    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.TERMS\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.PRIVACY\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.SHIPPING_POLICY\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.REFUND_POLICY\}/);
    assert.match(checkoutContent, /Pre-dispatch cancellation/);
    // The return window is the store's, and isn't promised when the store takes no returns (lib/policies).
    assert.match(checkoutContent, /const returnDays = returnWindowDays\(storefront\?\.policies\)/);
    assert.match(checkoutContent, /returnDays !== null && ` Delivered orders include a \$\{returnDays\}-day return window\.`/);
  });

  it('policy pages avoid fabricated fallback phone numbers or unconfigured personal credentials', () => {
    const contactUsContent = fs.readFileSync(path.resolve('src/pages/legal/ContactUs.tsx'), 'utf-8');
    const shippingContent = fs.readFileSync(path.resolve('src/pages/legal/ShippingPolicy.tsx'), 'utf-8');
    const refundContent = fs.readFileSync(path.resolve('src/pages/legal/RefundPolicy.tsx'), 'utf-8');
    const termsContent = fs.readFileSync(path.resolve('src/pages/legal/TermsOfService.tsx'), 'utf-8');

    // Ensure hardcoded personal phone number +91 7558176281 is not used as an inline fallback
    assert.doesNotMatch(contactUsContent, /\+91 7558176281/);
    assert.doesNotMatch(shippingContent, /\+91 7558176281/);
    assert.doesNotMatch(refundContent, /\+91 7558176281/);
    assert.doesNotMatch(termsContent, /\+91 7558176281/);
  });
});
