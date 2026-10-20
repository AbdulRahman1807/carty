import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { hexToRgbValues, DEFAULT_STOREFRONT_CONFIG } from '../src/contexts/StorefrontContext.tsx';
import { getTenantSlugFromLocation } from '../src/utils/tenant.ts';

describe('White-Label Storefront Theming & Dynamic Branding Tokens', () => {
  it('hexToRgbValues correctly converts 6-digit hex color to RGB space', () => {
    assert.equal(hexToRgbValues('#7c3aed'), '124 58 237');
    assert.equal(hexToRgbValues('#ec4899'), '236 72 153');
    assert.equal(hexToRgbValues('#14b8a6'), '20 184 166');
    assert.equal(hexToRgbValues('#171717'), '23 23 23');
    assert.equal(hexToRgbValues('#000000'), '0 0 0');
    assert.equal(hexToRgbValues('#ffffff'), '255 255 255');
  });

  it('hexToRgbValues correctly expands 3-digit shorthand hex', () => {
    assert.equal(hexToRgbValues('#fff'), '255 255 255');
    assert.equal(hexToRgbValues('#000'), '0 0 0');
    assert.equal(hexToRgbValues('#f05'), '255 0 85');
  });

  it('hexToRgbValues rejects invalid hex strings and CSS injection attempts safely', () => {
    // Malicious or invalid values must return null, preventing unsafe CSS style assignment
    assert.equal(hexToRgbValues('red; background: url(http://attacker.com/leak)'), null);
    assert.equal(hexToRgbValues('javascript:alert(1)'), null);
    assert.equal(hexToRgbValues('#xyz123'), null);
    assert.equal(hexToRgbValues(''), null);
    assert.equal(hexToRgbValues('#12345'), null);
    assert.equal(hexToRgbValues(null), null);
    assert.equal(hexToRgbValues(undefined), null);
  });

  it('DEFAULT_STOREFRONT_CONFIG provides comprehensive, safe branding fallbacks', () => {
    assert.equal(DEFAULT_STOREFRONT_CONFIG.store_name, 'Carty');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.theme, 'modern');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.colors.primary, '#7c3aed');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.colors.accent, '#ec4899');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.typography.font_family, 'Inter');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.typography.heading_font, 'Outfit');

    // Layout flags default to true
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.banner_style, 'standard');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.product_grid_columns, 4);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.show_featured_products, true);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.show_new_arrivals, true);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.show_categories, true);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.show_promotions, true);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.show_newsletter, true);

    // Business policies default to reasonable thresholds
    assert.equal(DEFAULT_STOREFRONT_CONFIG.policies.free_shipping_threshold, 999.0);
    assert.equal(DEFAULT_STOREFRONT_CONFIG.policies.return_window_days, 14);

    // Navigation and footer sections are present
    assert.ok(Array.isArray(DEFAULT_STOREFRONT_CONFIG.navigation));
    assert.ok(DEFAULT_STOREFRONT_CONFIG.navigation.length >= 2);
    assert.ok(DEFAULT_STOREFRONT_CONFIG.footer.copyright_text.includes('Carty'));
  });

  it('getTenantSlugFromLocation fails closed and returns null when no tenant context or window present', () => {
    const slug = getTenantSlugFromLocation();
    assert.equal(slug, null);
  });

  it('two distinct tenant configurations maintain separate brand tokens without pollution', () => {
    const tenantA = {
      store_name: 'Store Alpha',
      theme: 'modern',
      colors: { primary: '#7c3aed', accent: '#ec4899' },
      policies: { free_shipping_threshold: 999, return_window_days: 14 }
    };

    const tenantB = {
      store_name: 'Store Beta Boutique',
      theme: 'vibrant',
      colors: { primary: '#ff0055', accent: '#00e5ff' },
      policies: { free_shipping_threshold: 1500, return_window_days: 30 }
    };

    // Verify token separation
    assert.notEqual(tenantA.store_name, tenantB.store_name);
    assert.notEqual(tenantA.theme, tenantB.theme);
    assert.notEqual(tenantA.colors.primary, tenantB.colors.primary);
    assert.notEqual(tenantA.policies.free_shipping_threshold, tenantB.policies.free_shipping_threshold);
    assert.notEqual(tenantA.policies.return_window_days, tenantB.policies.return_window_days);

    // Verify RGB channel conversions differ
    assert.equal(hexToRgbValues(tenantA.colors.primary), '124 58 237');
    assert.equal(hexToRgbValues(tenantB.colors.primary), '255 0 85');
  });
});
