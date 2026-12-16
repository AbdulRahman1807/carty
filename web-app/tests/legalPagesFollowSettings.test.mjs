// The contact and terms pages say what the store's settings say: who the grievance officer is, and
// whether prices include GST.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router';

// The components are compiled for the classic JSX runtime here, so React must be in scope.
globalThis.React = React;

const { DEFAULT_STOREFRONT_CONFIG } = await import('../src/contexts/storefrontDefaults.ts');
const { StorefrontContext } = await import('../src/contexts/useStorefront.ts');
const { default: ContactUs } = await import('../src/pages/legal/ContactUs.tsx');
const { default: TermsOfService } = await import('../src/pages/legal/TermsOfService.tsx');

const render = (page, overrides) => renderToStaticMarkup(React.createElement(
  StorefrontContext.Provider,
  { value: { config: { ...DEFAULT_STOREFRONT_CONFIG, ...overrides } } },
  React.createElement(MemoryRouter, null, React.createElement(page)),
));

const GRIEVANCE = { name: 'Asha Verma', designation: 'Head of Customer Care', email: 'grievance@example.com', phone: '+91 98765 43210', address: '4 Park Street, Kolkata' };

describe('The contact page', () => {
  it("names the grievance officer and gives the officer's own details", () => {
    const html = render(ContactUs, {
      contact: { email: 'hello@example.com', phone: '+91 11111 11111', address: 'Shop address' },
      legal: { grievance_officer: GRIEVANCE },
    });
    for (const detail of Object.values(GRIEVANCE)) assert.ok(html.includes(detail), `${detail} is shown`);
  });

  it("falls back to the store's contact details when no officer's are set", () => {
    const html = render(ContactUs, { contact: { email: 'hello@example.com', phone: '', address: '' }, legal: {} });
    assert.ok(html.includes('hello@example.com'));
    assert.ok(html.includes('[Configured Grievance Officer Name]'));
  });
});

describe('The terms page', () => {
  it('says prices include GST, or that GST is added, as the store is set up', () => {
    const included = render(TermsOfService, { policies: { prices_include_tax: true } });
    const excluded = render(TermsOfService, { policies: { prices_include_tax: false } });
    assert.match(included, /are inclusive of applicable Goods and Services Tax/);
    assert.doesNotMatch(excluded, /are inclusive of applicable Goods and Services Tax/);
    assert.match(excluded, /exclusive of Goods and Services Tax \(GST\), which is added at checkout/);
  });
});
