import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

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

  it('App.tsx registers all 5 legal routes inside MainLayout', () => {
    const appTsxContent = fs.readFileSync(path.resolve('src/App.tsx'), 'utf-8');

    assert.match(appTsxContent, /<Route\s+path=\{ROUTES\.TERMS\}\s+element=\{<MainLayout><TermsOfService\s*\/>/);
    assert.match(appTsxContent, /<Route\s+path=\{ROUTES\.PRIVACY\}\s+element=\{<MainLayout><PrivacyPolicy\s*\/>/);
    assert.match(appTsxContent, /<Route\s+path=\{ROUTES\.REFUND_POLICY\}\s+element=\{<MainLayout><RefundPolicy\s*\/>/);
    assert.match(appTsxContent, /<Route\s+path=\{ROUTES\.SHIPPING_POLICY\}\s+element=\{<MainLayout><ShippingPolicy\s*\/>/);
    assert.match(appTsxContent, /<Route\s+path=\{ROUTES\.CONTACT_US\}\s+element=\{<MainLayout><ContactUs\s*\/>/);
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

  it('Checkout.tsx includes material disclosures and links to Terms, Privacy, Shipping, and Refund policies before order placement', () => {
    const checkoutContent = fs.readFileSync(path.resolve('src/pages/Checkout.tsx'), 'utf-8');

    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.TERMS\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.PRIVACY\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.SHIPPING_POLICY\}/);
    assert.match(checkoutContent, /<Link\s+to=\{ROUTES\.REFUND_POLICY\}/);
    assert.match(checkoutContent, /Pre-dispatch cancellation/);
    assert.match(checkoutContent, /14-day return window/);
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
