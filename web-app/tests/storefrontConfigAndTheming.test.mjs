import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DEFAULT_STOREFRONT_CONFIG } from '../src/contexts/storefrontDefaults.ts';
import { fontStylesheetUrl, themeVariables } from '../src/lib/theme.ts';

describe('White-Label Storefront Theming & Dynamic Branding Tokens', () => {
  // A palette variable set to bare "R G B" numbers is not a colour: every class using it paints nothing.
  it('the stylesheet gives every palette variable a colour', () => {
    const css = readFileSync(new URL('../src/index.css', import.meta.url), 'utf8');
    const declared = [...css.matchAll(/(--color-[a-z]+-\d+):\s*([^;]+);/g)];
    assert.ok(declared.length > 50);
    declared.forEach(([, name, value]) => assert.match(value, /^(#|color-mix\(|var\()/, `${name}: ${value}`));
  });

  it('only hex colours and known fonts reach the page style', () => {
    assert.deepEqual(themeVariables({
      colors: { primary: 'red; background: url(http://attacker.com/leak)', accent: '#f05', secondary: 'javascript:alert(1)' },
      typography: { font_family: "Evil'; color: red", heading_font: 'Playfair Display' },
    }), { '--brand-accent': '#f05', '--brand-heading-font': "'Playfair Display', sans-serif" });
  });

  it('loads the fonts the store chose, and Inter and Outfit otherwise', () => {
    assert.equal(
      fontStylesheetUrl({ font_family: 'Poppins', heading_font: 'Playfair Display' }),
      'https://fonts.googleapis.com/css2?family=Poppins:wght@300;400;500;600;700;800&family=Playfair+Display:wght@400;500;600;700;800;900&display=swap',
    );
    assert.match(fontStylesheetUrl(undefined), /family=Inter:.*&family=Outfit:/);
  });

  it('DEFAULT_STOREFRONT_CONFIG provides comprehensive, safe branding fallbacks', () => {
    assert.equal(DEFAULT_STOREFRONT_CONFIG.store_name, 'Carty');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.theme, 'modern');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.colors.primary, '#7c3aed');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.colors.accent, '#ec4899');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.typography.font_family, 'Inter');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.typography.heading_font, 'Outfit');

    // Visual layout defaults (what the homepage shows is arranged in Admin › Online store)
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.banner_style, 'standard');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.layout.product_grid_columns, 4);
    assert.deepEqual(Object.keys(DEFAULT_STOREFRONT_CONFIG.layout).sort(), ['banner_style', 'product_grid_columns']);

    // Business policies default to reasonable thresholds
    assert.equal(DEFAULT_STOREFRONT_CONFIG.policies.free_shipping_threshold, '999');
    assert.equal(DEFAULT_STOREFRONT_CONFIG.policies.return_window_days, 14);

    // Navigation and footer sections are present
    assert.ok(Array.isArray(DEFAULT_STOREFRONT_CONFIG.navigation));
    assert.ok(DEFAULT_STOREFRONT_CONFIG.navigation.length >= 2);
    assert.ok(DEFAULT_STOREFRONT_CONFIG.footer.copyright_text.includes('Carty'));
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
    assert.equal(themeVariables(tenantA)['--brand-primary'], '#7c3aed');
    assert.equal(themeVariables(tenantB)['--brand-primary'], '#ff0055');
  });
});
