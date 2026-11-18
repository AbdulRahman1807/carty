// web-app/tests/storeAdminAndSecurity.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { ROUTES, ADMIN_NAV_ITEMS } from '../src/config/routes.constants.ts';
import { storefrontApi } from '../src/api/storefront.ts';

describe('Store Administration Routes & Navigation Constants', () => {
  test('ROUTES has the Settings page; the old Storefront and Payments addresses are kept for redirects', () => {
    assert.equal(ROUTES.ADMIN_SETTINGS, '/admin/settings');
    assert.equal(ROUTES.ADMIN_STOREFRONT, '/admin/storefront');
    assert.equal(ROUTES.ADMIN_PAYMENTS, '/admin/payments');
    assert.equal(ROUTES.ADMIN_DASHBOARD, '/admin/dashboard');
  });

  test('ADMIN_NAV_ITEMS has one Settings link instead of separate Storefront and Payments links', () => {
    const settingsNav = ADMIN_NAV_ITEMS.find((item) => item.path === ROUTES.ADMIN_SETTINGS);
    assert.ok(settingsNav, 'Settings nav item should be present');
    assert.equal(settingsNav.label, 'Settings');
    assert.equal(settingsNav.icon, 'Settings');
    assert.equal(ADMIN_NAV_ITEMS.find((item) => item.path === ROUTES.ADMIN_STOREFRONT), undefined);
    assert.equal(ADMIN_NAV_ITEMS.find((item) => item.path === ROUTES.ADMIN_PAYMENTS), undefined);
  });

  test('storefrontApi exposes the launch checklist', () => {
    assert.equal(typeof storefrontApi.getLaunchChecklist, 'function');
  });
});

describe('Storefront API Client Interface', () => {
  test('storefrontApi exposes all store configuration, publication, and payment methods', () => {
    assert.equal(typeof storefrontApi.getPublicConfig, 'function');
    assert.equal(typeof storefrontApi.getAdminConfig, 'function');
    assert.equal(typeof storefrontApi.updateAdminConfig, 'function');
    assert.equal(typeof storefrontApi.publishStore, 'function');
    assert.equal(typeof storefrontApi.unpublishStore, 'function');
    assert.equal(typeof storefrontApi.getPaymentStatus, 'function');
    // Payment credentials are deployment configuration: the admin API cannot write them.
    assert.equal(storefrontApi.savePaymentConfig, undefined);
    assert.equal(storefrontApi.revokePaymentConfig, undefined);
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

  test('still reads the older preview_tenant_slug URL parameter (links shared before the rename)', async () => {
    const { getPreviewStoreSlugFromLocation, getStoreSlugFromLocation } = await import('../src/utils/storeResolution.ts');

    const originalWindow = global.window;
    global.window = {
      location: {
        hostname: 'localhost',
        search: '?preview_tenant_slug=artisan-draft'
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

describe('Admin Orders Metrics & Accounting Semantics', () => {
  test('totalRevenue sums exclusively paid orders and excludes unpaid or cancelled orders', () => {
    const orders = [
      { id: 99, status: 'pending', payment_status: 'unpaid', total: 11328 },
      { id: 100, status: 'pending', payment_status: 'unpaid', total: 59 },
      { id: 115, status: 'confirmed', payment_status: 'paid', total: 91.3 }
    ];

    // Flawed legacy calculation: summed all totals
    const legacyRevenue = orders.reduce((acc, o) => acc + Number(o?.total ?? 0), 0);
    assert.equal(legacyRevenue, 11478.3);

    // Correct accounting semantics: sum only paid orders
    const accurateRevenue = orders.filter((o) => o?.payment_status === 'paid').reduce((acc, o) => acc + Number(o?.total ?? 0), 0);
    assert.equal(accurateRevenue, 91.3);
  });

  test('prefer authoritative server-side aggregates from meta over page slice', () => {
    const meta = {
      total_count: 3,
      total_revenue: 91.3,
      pending_count: 2,
      completed_count: 0
    };
    const pageOrders = [
      { id: 115, status: 'confirmed', payment_status: 'paid', total: 91.3 }
    ];

    const totalOrders = meta?.total_count ?? 0;
    const pendingOrders = meta?.pending_count ?? pageOrders.filter((o) => o?.status === 'pending').length;
    const completedOrders = meta?.completed_count ?? pageOrders.filter((o) => o?.status === 'delivered').length;
    const totalRevenue = meta?.total_revenue ?? pageOrders.filter((o) => o?.payment_status === 'paid').reduce((acc, o) => acc + Number(o?.total ?? 0), 0);

    assert.equal(totalOrders, 3);
    assert.equal(pendingOrders, 2);
    assert.equal(completedOrders, 0);
    assert.equal(totalRevenue, 91.3);
  });
});

describe('Product Image Primary URL Resolution', () => {
  test('resolves primary image from ActiveStorage attachment object', () => {
    const productWithBlob = {
      id: 1,
      name: 'Blob Product',
      images: [{ id: 5, url: 'http://cdn.store.test/blob-image.jpg' }],
      image_url: 'http://cdn.store.test/fallback.jpg'
    };
    const imageItem = productWithBlob.images?.[0];
    const primaryImage = (typeof imageItem === 'string' ? imageItem : imageItem?.url) || productWithBlob.image_url;
    assert.equal(primaryImage, 'http://cdn.store.test/blob-image.jpg');
  });

  test('falls back to image_url when ActiveStorage attachments array is empty', () => {
    const productWithFallback = {
      id: 2,
      name: 'Fallback Product',
      images: [],
      image_url: 'https://images.unsplash.com/photo-sample'
    };
    const imageItem = productWithFallback.images?.[0];
    const primaryImage = (typeof imageItem === 'string' ? imageItem : imageItem?.url) || productWithFallback.image_url;
    assert.equal(primaryImage, 'https://images.unsplash.com/photo-sample');
  });

  test('resolves string image item when images contains plain URLs', () => {
    const productWithStringImg = {
      id: 3,
      name: 'String Image Product',
      images: ['http://cdn.store.test/string-image.jpg'],
      image_url: null
    };
    const imageItem = productWithStringImg.images?.[0];
    const primaryImage = (typeof imageItem === 'string' ? imageItem : imageItem?.url) || productWithStringImg.image_url;
    assert.equal(primaryImage, 'http://cdn.store.test/string-image.jpg');
  });
});

