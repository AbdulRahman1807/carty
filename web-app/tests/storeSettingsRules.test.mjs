// The store-settings page's rules that need no screen (src/lib/storeSettings.ts): which tab is open,
// how the saved store becomes the forms, how the forms become the save request, what stops a save,
// and when the legal details are complete enough to publish.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const {
  SETTINGS_TABS, EDITABLE_TABS, tabFromParam, GST_RATES, INITIAL_CONTACT, INITIAL_LEGAL, INITIAL_BUSINESS, NO_BRANDING,
  settingsFromAdminConfig, settingsProblem, settingsPayload, isLegalConfigured,
} = await import('../src/lib/storeSettings.ts');
const { DEFAULT_STOREFRONT_CONFIG } = await import('../src/contexts/storefrontDefaults.ts');

const organization = { id: 1, name: 'Org Name', slug: 'org', status: 'published' };
const config = (overrides = {}) => ({ organization, storefront_config: {}, business_settings: undefined, ...overrides });
const form = (overrides = {}) => ({
  storeName: ' Acme ', tagline: ' Good ', description: ' Goods ',
  contact: { email: ' a@acme.test ', phone: '', address: '  ' },
  legal: { ...INITIAL_LEGAL },
  business: { ...INITIAL_BUSINESS, cod_max_order_value: ' 500 ', standard_delivery_days: ' 2-3 days ', remote_delivery_days: ' ' },
  notificationEmails: 'a@acme.test; b@acme.test, c@acme.test',
  blockedPins: '560001, 7440 560001',
  returnReasons: ' Damaged \n\n  Arrived late  \n',
  reviewPrompt: ' How did it cut? ',
  chatPlaceholder: '   ',
  ...overrides,
});

describe('The tabs', () => {
  it('are seven, in order, and four of them have a form to save', () => {
    assert.deepEqual(SETTINGS_TABS.map((tab) => tab.id), ['store', 'legal', 'shipping', 'payments', 'team', 'activity', 'status']);
    assert.deepEqual(EDITABLE_TABS, ['store', 'legal', 'shipping', 'payments']);
  });

  it('open from the address, falling back to Store details for nothing or a name that is not a tab', () => {
    assert.equal(tabFromParam('legal'), 'legal');
    assert.equal(tabFromParam('status'), 'status');
    for (const param of [null, '', 'nonsense', 'STORE ']) assert.equal(tabFromParam(param), 'store');
  });
});

describe('The saved store, as the forms hold it', () => {
  it('leaves every form as it starts when the server sends no sections', () => {
    const loaded = settingsFromAdminConfig(config());

    assert.deepEqual(loaded.contact, INITIAL_CONTACT);
    assert.deepEqual(loaded.legal, INITIAL_LEGAL);
    assert.deepEqual(loaded.business, INITIAL_BUSINESS);
    assert.equal(loaded.notificationEmails, '');
    assert.equal(loaded.blockedPins, '');
    assert.deepEqual(loaded.branding, NO_BRANDING);
    assert.equal(loaded.taxRegistration, null);
  });

  it('names the store from its configuration, else from the organization, else leaves it empty', () => {
    assert.equal(settingsFromAdminConfig(config({ storefront_config: { store_name: 'Config Name' } })).storeName, 'Config Name');
    assert.equal(settingsFromAdminConfig(config()).storeName, 'Org Name');
    assert.equal(settingsFromAdminConfig(config({ organization: { ...organization, name: '' } })).storeName, '');
  });

  it('fills blanks in the contact and legal sections, and keeps the grievance officer\'s default designation', () => {
    const loaded = settingsFromAdminConfig(config({
      storefront_config: { contact: { email: 'a@acme.test', phone: null }, legal: { gstin: '27ABCDE1234F1Z5', gst_exempt: 1, grievance_officer: { name: 'Asha' } } },
    }));

    assert.deepEqual(loaded.contact, { email: 'a@acme.test', phone: '', address: '' });
    assert.equal(loaded.legal.gstin, '27ABCDE1234F1Z5');
    assert.equal(loaded.legal.gst_exempt, true);
    assert.equal(loaded.legal.entity_structure, 'sole_proprietorship');
    assert.deepEqual(loaded.legal.grievance_officer, {
      name: 'Asha', designation: 'Consumer Grievance Redressal Officer', email: '', phone: '', address: '',
    });
  });

  it('reads the business settings as numbers, falling back to the defaults for what is missing', () => {
    const loaded = settingsFromAdminConfig(config({
      business_settings: { shipping_flat_rate: '75.5', free_shipping_threshold: 0, tax_rate: '0.05', return_window_days: '7' },
    }));

    assert.equal(loaded.business.shipping_flat_rate, 75.5);
    assert.equal(loaded.business.free_shipping_threshold, 0);
    assert.equal(loaded.business.remote_surcharge, 100);
    assert.equal(loaded.business.tax_rate, 0.05);
    assert.equal(loaded.business.return_window_days, 7);
    assert.equal(loaded.business.invoice_prefix, 'INV');
    assert.equal(loaded.business.credit_note_prefix, 'CN');
    assert.equal(loaded.business.shipping_tax_method, 'highest_rate');
  });

  it('reads cash on delivery as off unless it is true, and review requests as on unless they are false, whether sent as a boolean or as text', () => {
    const cod = (value) => settingsFromAdminConfig(config({ business_settings: { cod_enabled: value } })).business.cod_enabled;
    const reviews = (value) => settingsFromAdminConfig(config({ business_settings: { review_requests_enabled: value } })).business.review_requests_enabled;

    assert.deepEqual([true, 'true'].map(cod), [true, true]);
    assert.deepEqual([false, 'false', undefined, 'yes', 1].map(cod), [false, false, false, false, false]);
    assert.deepEqual([false, 'false'].map(reviews), [false, false]);
    assert.deepEqual([true, 'true', undefined, 'no', 0].map(reviews), [true, true, true, true, true]);
  });

  it('prices include tax unless the server says false, and the limit is text, empty for none', () => {
    const business = (settings) => settingsFromAdminConfig(config({ business_settings: settings })).business;

    assert.equal(business({}).prices_include_tax, true);
    assert.equal(business({ prices_include_tax: false }).prices_include_tax, false);
    assert.equal(business({ cod_max_order_value: 4000 }).cod_max_order_value, '4000');
    assert.equal(business({ cod_max_order_value: null }).cod_max_order_value, '');
  });

  it('shows the staff emails and blocked PIN codes as one comma-separated field each', () => {
    const loaded = settingsFromAdminConfig(config({
      business_settings: { order_notification_emails: ['a@acme.test', 'b@acme.test'], unserviceable_pincodes: ['560001', '7440'] },
    }));

    assert.equal(loaded.notificationEmails, 'a@acme.test, b@acme.test');
    assert.equal(loaded.blockedPins, '560001, 7440');
    assert.equal(settingsFromAdminConfig(config({ business_settings: {} })).notificationEmails, '');
  });

  it('keeps the tax registration and the branding it was sent', () => {
    const taxRegistration = { status: 'configured', seller_state: 'Goa', gstin_state: null, source: 'gst_state', fiscal_year: '2026-27', locked_prefixes: [] };
    const branding = { logo: null, favicon: { url: '/f.png', filename: 'f.png' } };
    const loaded = settingsFromAdminConfig(config({ tax_registration: taxRegistration, branding }));

    assert.equal(loaded.taxRegistration, taxRegistration);
    assert.equal(loaded.branding, branding);
  });
});

describe("The store's wording", () => {
  const saved = { return_reasons: ['Arrived late', 'Other'], review_prompt: 'How did it cut?', chat_placeholder: 'Ask about steels' };

  it('is shown in the form with the return reasons one to a line, and the defaults where the server sends none', () => {
    const loaded = settingsFromAdminConfig(config({ storefront_config: { wording: saved } }));
    assert.equal(loaded.returnReasons, 'Arrived late\nOther');
    assert.equal(loaded.reviewPrompt, 'How did it cut?');
    assert.equal(loaded.chatPlaceholder, 'Ask about steels');

    const bare = settingsFromAdminConfig(config());
    assert.equal(bare.returnReasons, DEFAULT_STOREFRONT_CONFIG.wording.return_reasons.join('\n'));
    assert.equal(bare.reviewPrompt, DEFAULT_STOREFRONT_CONFIG.wording.review_prompt);
    assert.equal(bare.chatPlaceholder, DEFAULT_STOREFRONT_CONFIG.wording.chat_placeholder);
  });

  it('is saved as a list without blank lines, and a cleared prompt is sent as null so the default comes back', () => {
    assert.deepEqual(settingsPayload(form()).storefront_config.wording, {
      return_reasons: ['Damaged', 'Arrived late'], review_prompt: 'How did it cut?', chat_placeholder: null,
    });
  });

  it('stops a save on Store details when the return reasons are none, too many, too long or repeated', () => {
    const problem = (returnReasons) => settingsProblem({ notificationEmails: '', blockedPins: '', returnReasons });
    const refused = (message) => ({ tab: 'store', message: `Return reasons: ${message}`, toastId: 'settings-return-reasons' });
    const eleven = Array.from({ length: 11 }, (_, n) => `Reason ${n}`).join('\n');

    assert.deepEqual(problem(' \n '), refused('give 1 to 10, one per line.'));
    assert.deepEqual(problem(eleven), refused('give 1 to 10, one per line.'));
    assert.deepEqual(problem('a'.repeat(61)), refused('keep each to 60 characters or fewer.'));
    assert.deepEqual(problem('Other\nOTHER'), refused('list each one once.'));
    assert.equal(problem('a'.repeat(60)), null);
  });
});

describe('What stops a save', () => {
  it('is a staff email that is not an address, shown on Store details', () => {
    assert.deepEqual(settingsProblem({ notificationEmails: 'good@acme.test, nope', blockedPins: '', returnReasons: 'Other' }), {
      tab: 'store', message: 'Order notification emails: Not a valid email: nope', toastId: 'settings-notification-emails',
    });
  });

  it('is a blocked PIN that is not a PIN, shown on Shipping & returns', () => {
    assert.deepEqual(settingsProblem({ notificationEmails: '', blockedPins: '560001, 0123', returnReasons: 'Other' }), {
      tab: 'shipping', message: "PIN codes we can't deliver to: Use 3 to 6 digits, not starting with 0: 0123", toastId: 'settings-blocked-pins',
    });
  });

  it('names the emails first when both are wrong, and nothing when both are fine or empty', () => {
    assert.equal(settingsProblem({ notificationEmails: 'nope', blockedPins: 'abc', returnReasons: 'Other' }).tab, 'store');
    assert.equal(settingsProblem({ notificationEmails: 'a@acme.test', blockedPins: '560001', returnReasons: 'Other' }), null);
    assert.equal(settingsProblem({ notificationEmails: '', blockedPins: '', returnReasons: 'Other' }), null);
  });
});

describe('The save request', () => {
  it('trims the text, sends emptied contact and legal details as null, and splits the two lists', () => {
    const payload = settingsPayload(form());

    assert.equal(payload.name, 'Acme');
    assert.deepEqual(payload.storefront_config.contact, { email: 'a@acme.test', phone: null, address: null });
    assert.equal(payload.storefront_config.store_name, 'Acme');
    assert.equal(payload.storefront_config.tagline, 'Good');
    assert.equal(payload.storefront_config.description, 'Goods');
    assert.deepEqual(payload.business_settings.order_notification_emails, ['a@acme.test', 'b@acme.test', 'c@acme.test']);
    assert.deepEqual(payload.business_settings.unserviceable_pincodes, ['560001', '7440']);
  });

  it('sends the business settings as they are, including those no form edits, with the text ones trimmed', () => {
    const { business_settings: sent } = settingsPayload(form());

    assert.equal(sent.remote_surcharge, 100);
    assert.equal(sent.tax_rate, 0.18);
    assert.equal(sent.cod_enabled, false);
    assert.equal(sent.cod_max_order_value, '500');
    assert.equal(sent.standard_delivery_days, '2-3 days');
    assert.equal(sent.remote_delivery_days, '');
  });

  it('sends the entity structure, GST exemption and officer designation with their defaults when cleared', () => {
    const legal = { ...INITIAL_LEGAL, entity_structure: '', gst_exempt: undefined, grievance_officer: { name: ' Asha ', designation: '  ' } };
    const sent = settingsPayload(form({ legal })).storefront_config.legal;

    assert.equal(sent.entity_structure, 'sole_proprietorship');
    assert.equal(sent.gst_exempt, false);
    assert.deepEqual(sent.grievance_officer, {
      name: 'Asha', designation: 'Consumer Grievance Redressal Officer', email: null, phone: null, address: null,
    });
  });

  it('still says a detail was emptied once it is sent as JSON, so the server clears it', () => {
    const body = JSON.parse(JSON.stringify(settingsPayload(form())));

    assert.deepEqual(body.storefront_config.contact, { email: 'a@acme.test', phone: null, address: null });
    assert.equal(body.storefront_config.legal.registered_address, null);
  });
});

describe('Whether the legal details are complete enough to publish', () => {
  const contact = { email: '', phone: '', address: '' };
  const complete = {
    ...INITIAL_LEGAL, legal_entity_name: 'Acme Retail', registered_address: '1 Road', customer_support_email: 'care@acme.test',
    grievance_officer: { name: 'Asha', email: 'g@acme.test' },
  };

  it('needs a name, an address, a way to reach support and a named grievance officer', () => {
    assert.equal(isLegalConfigured(complete, 'Acme', contact), true);
    assert.equal(isLegalConfigured({ ...complete, grievance_officer: { name: '  ', email: 'g@acme.test' } }, 'Acme', contact), false);
    assert.equal(isLegalConfigured({ ...complete, registered_address: '' }, 'Acme', contact), false);
    assert.equal(isLegalConfigured({ ...complete, customer_support_email: '', grievance_officer: { name: 'Asha' } }, 'Acme', contact), false);
  });

  it('lets the store name, contact address and contact details stand in for what the legal form leaves empty', () => {
    const bare = { ...INITIAL_LEGAL, grievance_officer: { name: 'Asha' } };

    assert.equal(isLegalConfigured(bare, '', contact), false);
    assert.equal(isLegalConfigured(bare, 'Acme', { email: 'help@acme.test', phone: '', address: '2 Road' }), true);
    assert.equal(isLegalConfigured(bare, 'Acme', { email: '', phone: '+91 98765 43210', address: '2 Road' }), false, 'a phone covers support, but the officer still needs an email');
  });

  it('asks companies and LLPs for a registration number, and no one else', () => {
    for (const entity_structure of ['private_limited_company', 'public_limited_company', 'limited_liability_partnership']) {
      assert.equal(isLegalConfigured({ ...complete, entity_structure, registration_number: '' }, 'Acme', contact), false, entity_structure);
      assert.equal(isLegalConfigured({ ...complete, entity_structure, registration_number: 'X1' }, 'Acme', contact), true, entity_structure);
    }
    for (const entity_structure of ['sole_proprietorship', 'partnership', 'other']) {
      assert.equal(isLegalConfigured({ ...complete, entity_structure, registration_number: '' }, 'Acme', contact), true, entity_structure);
    }
  });
});

describe('The GST rates', () => {
  it('are the official ones, as fractions, in ascending order', () => {
    const rates = GST_RATES.map(([rate]) => rate);

    assert.deepEqual(rates, [0, 0.0025, 0.015, 0.03, 0.05, 0.18, 0.4]);
    assert.deepEqual([...rates].sort((a, b) => a - b), rates);
  });
});
