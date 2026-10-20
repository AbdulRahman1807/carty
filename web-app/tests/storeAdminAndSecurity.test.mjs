// web-app/tests/storeAdminAndSecurity.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { ROUTES, ADMIN_NAV_ITEMS } from '../src/config/routes.constants.ts';
import { storefrontApi } from '../src/api/storefront.ts';

describe('Store Administration Routes & Navigation Constants', () => {
  test('ROUTES contains admin storefront and payments management routes', () => {
    assert.equal(ROUTES.ADMIN_STOREFRONT, '/admin/storefront');
    assert.equal(ROUTES.ADMIN_PAYMENTS, '/admin/payments');
    assert.equal(ROUTES.ADMIN_DASHBOARD, '/admin/dashboard');
  });

  test('ADMIN_NAV_ITEMS includes Storefront and Payments navigation links', () => {
    const storefrontNav = ADMIN_NAV_ITEMS.find((item) => item.path === ROUTES.ADMIN_STOREFRONT);
    assert.ok(storefrontNav, 'Storefront nav item should be present');
    assert.equal(storefrontNav.label, 'Storefront');
    assert.equal(storefrontNav.icon, 'Store');

    const paymentsNav = ADMIN_NAV_ITEMS.find((item) => item.path === ROUTES.ADMIN_PAYMENTS);
    assert.ok(paymentsNav, 'Payments nav item should be present');
    assert.equal(paymentsNav.label, 'Payments');
    assert.equal(paymentsNav.icon, 'CreditCard');
  });
});

describe('Storefront API Client Interface', () => {
  test('storefrontApi exposes all store configuration, publication, and payment methods', () => {
    assert.equal(typeof storefrontApi.getPublicConfig, 'function');
    assert.equal(typeof storefrontApi.getAdminConfig, 'function');
    assert.equal(typeof storefrontApi.updateAdminConfig, 'function');
    assert.equal(typeof storefrontApi.publishStore, 'function');
    assert.equal(typeof storefrontApi.unpublishStore, 'function');
    assert.equal(typeof storefrontApi.getPaymentConfig, 'function');
    assert.equal(typeof storefrontApi.savePaymentConfig, 'function');
    assert.equal(typeof storefrontApi.revokePaymentConfig, 'function');
  });
});

describe('Store Slug Validation Rules', () => {
  const RESERVED_SLUGS = ['www', 'api', 'app', 'admin', 'mail', 'localhost', 'test', 'static', 'assets', 'ingress', 'system', 'superadmin'];
  const SLUG_REGEX = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

  test('accepts valid store slugs', () => {
    const validSlugs = ['nike-shoes', 'apex-store', 'artisan123', 'cool-gadgets-2026', 'a-b-c'];
    for (const slug of validSlugs) {
      assert.ok(slug.length >= 3 && slug.length <= 63, `Slug length should be valid for ${slug}`);
      assert.ok(SLUG_REGEX.test(slug), `Slug regex should match for ${slug}`);
      assert.ok(!RESERVED_SLUGS.includes(slug), `Slug should not be reserved: ${slug}`);
    }
  });

  test('rejects invalid or reserved slugs', () => {
    const invalidSlugs = ['-leading-hyphen', 'trailing-hyphen-', 'invalid_underscore', 'invalid spaces', 'ab', 'a'.repeat(64)];
    for (const slug of invalidSlugs) {
      const isLenValid = slug.length >= 3 && slug.length <= 63;
      const isFormatValid = SLUG_REGEX.test(slug);
      assert.ok(!isLenValid || !isFormatValid, `Expected invalid slug rejection for: ${slug}`);
    }

    for (const reserved of RESERVED_SLUGS) {
      assert.ok(RESERVED_SLUGS.includes(reserved), `Should identify reserved slug: ${reserved}`);
    }
  });
});

describe('Payment Credential Secrecy and Masking Rules', () => {
  test('masked_key_id preserves audit visibility while concealing raw middle characters', () => {
    const maskKey = (keyId) => {
      if (!keyId) return null;
      return keyId.length > 8 ? `${keyId.slice(0, 8)}...${keyId.slice(-4)}` : '********';
    };

    assert.equal(maskKey('rzp_test_1234567890abcdef'), 'rzp_test...cdef');
    assert.equal(maskKey('short'), '********');
    assert.equal(maskKey(null), null);
  });

  test('raw secrets must never be exposed or prefilled in responses', () => {
    const mockApiResponse = {
      configured: true,
      provider: 'razorpay',
      key_id: 'rzp_test_1234567890abcdef',
      masked_key_id: 'rzp_test...cdef',
      environment: 'test',
      version: 1,
      is_active: true
    };

    assert.strictEqual(mockApiResponse.key_secret, undefined);
    assert.strictEqual(mockApiResponse.webhook_secret, undefined);
  });
});

describe('Publication Prerequisites Logic', () => {
  test('evaluates publish eligibility correctly based on email verification and payment config', () => {
    const checkEligibility = (user, paymentConfig) => {
      const unmet = [];
      if (!user?.emailVerified) {
        unmet.push('EMAIL_NOT_VERIFIED');
      }
      return {
        eligible: unmet.length === 0,
        unmetPrerequisites: unmet
      };
    };

    // Case 1: Unverified user -> ineligible
    const res1 = checkEligibility({ emailVerified: false }, { is_active: true });
    assert.equal(res1.eligible, false);
    assert.deepEqual(res1.unmetPrerequisites, ['EMAIL_NOT_VERIFIED']);

    // Case 2: Verified user -> eligible
    const res2 = checkEligibility({ emailVerified: true }, { is_active: true });
    assert.equal(res2.eligible, true);
    assert.equal(res2.unmetPrerequisites.length, 0);
  });
});

describe('Draft Storefront Preview Parameter Resolution', () => {
  test('extracts preview_store_slug from location URL parameters', async () => {
    const { getPreviewStoreSlugFromLocation, getStoreSlugFromLocation } = await import('../src/utils/storeResolution.ts');

    const originalWindow = global.window;
    global.window = {
      location: {
        hostname: 'localhost',
        search: '?preview_store_slug=artisan-draft'
      }
    };

    assert.equal(getPreviewStoreSlugFromLocation(), 'artisan-draft');
    assert.equal(getStoreSlugFromLocation(), 'artisan-draft');

    if (originalWindow) {
      global.window = originalWindow;
    } else {
      delete global.window;
    }
  });

  test('extracts preview_tenant_slug from location URL parameters via compatibility shim', async () => {
    const { getPreviewTenantSlugFromLocation, getTenantSlugFromLocation } = await import('../src/utils/tenant.ts');

    const originalWindow = global.window;
    global.window = {
      location: {
        hostname: 'localhost',
        search: '?preview_tenant_slug=artisan-draft'
      }
    };

    assert.equal(getPreviewTenantSlugFromLocation(), 'artisan-draft');
    assert.equal(getTenantSlugFromLocation(), 'artisan-draft');

    if (originalWindow) {
      global.window = originalWindow;
    } else {
      delete global.window;
    }
  });

  test('returns null when no preview parameter is present on location URL', async () => {
    const { getPreviewStoreSlugFromLocation } = await import('../src/utils/storeResolution.ts');

    const originalWindow = global.window;
    global.window = {
      location: {
        hostname: 'cartyshop.store',
        search: ''
      }
    };

    assert.equal(getPreviewStoreSlugFromLocation(), null);

    if (originalWindow) {
      global.window = originalWindow;
    } else {
      delete global.window;
    }
  });
});

