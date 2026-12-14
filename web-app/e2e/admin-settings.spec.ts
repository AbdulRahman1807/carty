import { expect, test, type Page } from '@playwright/test';
import { open, signIn } from './checkout';
import { failRequest } from './checkoutMocks';
import { OWNER } from './constants';
import { BUSINESS, STORE, mockSettings, mockStatusChange, unverifiedOwner } from './settingsMocks';
import { releaseRoutes } from './routes';

// What the owner sees and sends on Settings: the tabs, what is loaded into each form, what one save
// sends, what is refused before it is sent, and publishing. These pin the page down so it can be
// restructured without changing what it does. A save is answered by the spec, except in the one
// that really saves, so the seeded store is the same for every other spec.

test.afterEach(releaseRoutes);

const openSettings = async (page: Page, query = '') => {
  await open(page, `/admin/settings${query}`);
  await expect(page.getByRole('tab', { name: 'Store details' })).toBeVisible();
};
const tab = (page: Page, name: string) => page.getByRole('tab', { name });
const save = (page: Page) => page.getByRole('button', { name: 'Save changes' }).first();

test.describe('store settings', () => {
  test.beforeEach(async ({ page }) => {
    await signIn(page, OWNER);
  });

  test('opens on Store details, follows ?tab=, and offers Save only where there is a form', async ({ page }) => {
    await mockSettings(page);
    await openSettings(page);

    await expect(page.getByRole('heading', { name: 'Brand Identity' })).toBeVisible();
    await expect(page.getByLabel('Store Name')).toHaveValue(STORE.store_name);
    await expect(page.getByRole('tab')).toHaveText([
      'Store details',
      'Legal & tax',
      'Shipping & returns',
      'Payments',
      'Team',
      'Activity',
      'Store status',
    ]);
    await expect(tab(page, 'Store details')).toHaveAttribute('aria-selected', 'true');
    await expect(page.getByRole('button', { name: 'Save changes' })).toHaveCount(2);

    for (const [name, heading] of [
      ['Legal & tax', 'Merchant Legal Disclosures & Identity'],
      ['Shipping & returns', 'Shipping & returns'],
      ['Payments', 'Cash on delivery'],
    ] as const) {
      await tab(page, name).click();
      await expect(page.getByRole('heading', { name: heading })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Save changes' })).toHaveCount(2);
    }
    for (const name of ['Team', 'Activity', 'Store status']) {
      await tab(page, name).click();
      await expect(tab(page, name)).toHaveAttribute('aria-selected', 'true');
      await expect(page.getByRole('button', { name: 'Save changes' })).toHaveCount(0);
    }
    await expect(page.getByRole('heading', { name: 'Your store is published' })).toBeVisible();

    await tab(page, 'Store details').click();
    await expect(page).not.toHaveURL(/tab=/);
    await tab(page, 'Shipping & returns').click();
    await expect(page).toHaveURL(/tab=shipping/);

    await openSettings(page, '?tab=legal');
    await expect(tab(page, 'Legal & tax')).toHaveAttribute('aria-selected', 'true');
    await openSettings(page, '?tab=nonsense');
    await expect(tab(page, 'Store details')).toHaveAttribute('aria-selected', 'true');
  });

  test('every form shows what the store has saved', async ({ page }) => {
    await mockSettings(page);
    await openSettings(page);

    await expect(page.getByLabel('Store Name')).toHaveValue('Acme Stores');
    await expect(page.getByLabel('Tagline')).toHaveValue('Quality goods');
    await expect(page.getByLabel('Store Description')).toHaveValue('We sell things');
    await expect(page.getByLabel('Customer Support Email', { exact: true })).toHaveValue('help@acme.test');
    await expect(page.getByLabel('Phone Number')).toHaveValue('+91 98765 43210');
    await expect(page.getByLabel('Physical / Registered Address')).toHaveValue('12 MG Road, Mumbai');
    await expect(page.getByLabel('Order notification emails')).toHaveValue('a@acme.test, b@acme.test');
    // Stored as the text "false": the review-request box is off.
    await expect(page.getByLabel(/Ask customers to review their order/)).not.toBeChecked();

    await tab(page, 'Shipping & returns').click();
    await expect(page.getByLabel('Shipping flat rate (₹)')).toHaveValue('60');
    await expect(page.getByLabel('Free shipping above (₹)')).toHaveValue('1000');
    await expect(page.getByLabel('Return window (days)')).toHaveValue('10');
    await expect(page.getByLabel('Standard delivery time')).toHaveValue('2-4 days');
    await expect(page.getByLabel('Remote-area delivery time')).toHaveValue('');
    await expect(page.getByLabel("PIN codes we can't deliver to")).toHaveValue('560001, 7440');

    await tab(page, 'Legal & tax').click();
    await expect(page.getByLabel('Legal Entity Structure')).toHaveValue('limited_liability_partnership');
    await expect(page.getByLabel('Registered Legal Entity / Trade Name')).toHaveValue('Acme Retail LLP');
    await expect(page.getByLabel(/LLP Identification Number/)).toHaveValue('AAA-1234');
    await expect(page.getByLabel('Goods and Services Tax Identification Number (GSTIN)')).toHaveValue('27ABCDE1234F1Z5');
    await expect(page.getByLabel('Registered Office Address')).toHaveValue('1 Registered Road, Mumbai');
    await expect(page.getByLabel('Grievance Officer Full Name')).toHaveValue('Rajesh Kumar');
    await expect(page.getByLabel('Designation')).toHaveValue('Grievance Officer');
    await expect(page.getByLabel('Grievance Email Address')).toHaveValue('grievance@acme.test');
    await expect(page.getByLabel('GST registration state')).toHaveValue('Maharashtra');
    await expect(page.getByLabel('Default GST rate')).toHaveValue('0.18');
    await expect(page.getByLabel('GST on shipping (mixed-rate carts)')).toHaveValue('proportional');
    await expect(page.getByLabel('Invoice number prefix')).toHaveValue('ACM');
    await expect(page.getByLabel('Credit note prefix')).toHaveValue('CRN');

    await tab(page, 'Payments').click();
    // Stored as the text "true": cash on delivery is on, with its limit.
    await expect(page.getByLabel(/Offer cash on delivery/)).toBeChecked();
    await expect(page.getByLabel('Largest cash-on-delivery order (₹)')).toHaveValue('4000');
  });

  test('one save sends everything the forms hold, cleaned up the way the server expects it', async ({ page }) => {
    const saves = await mockSettings(page);
    await openSettings(page);

    await page.getByLabel('Store Name').fill('  Acme Stores Ltd ');
    await page.getByLabel('Tagline').fill('Better goods');
    await page.getByLabel('Return reasons').fill('Arrived late\n\n  Other ');
    await page.getByLabel('Review question').fill('  How did it cut? ');
    await page.getByLabel('Chat box hint').fill('');
    await page.getByLabel('Customer Support Email', { exact: true }).fill('support@acme.test');
    await page.getByLabel('Physical / Registered Address').fill('');
    await page.getByLabel('Order notification emails').fill('x@acme.test; y@acme.test, z@acme.test');
    await page.getByLabel(/Ask customers to review their order/).check();

    await tab(page, 'Shipping & returns').click();
    await page.getByLabel('Shipping flat rate (₹)').fill('75.5');
    await page.getByLabel('Free shipping above (₹)').fill('0');
    await page.getByLabel('Return window (days)').fill('12');
    await page.getByLabel('Standard delivery time').fill('  1-2 days ');
    await page.getByLabel("PIN codes we can't deliver to").fill('560002\n7441, 560002');

    await tab(page, 'Legal & tax').click();
    await page.getByLabel('Legal Entity Structure').selectOption('private_limited_company');
    await page.getByLabel(/Corporate Identification Number/).fill('u74999mh2023ptc123456');
    await page.getByLabel('Registered Office Address').fill('');
    await page.getByLabel('Grievance Officer Full Name').fill('Asha Rao');
    await page.getByLabel('Designation').fill('');
    await page.getByLabel('GST registration state').fill('Karnataka');
    await page.getByLabel('Default GST rate').selectOption('0.05');
    await page.getByLabel('Product prices include GST').uncheck();
    await page.getByLabel('GST on shipping (mixed-rate carts)').selectOption('highest_rate');
    await page.getByLabel('Invoice number prefix').fill('inv-26!');
    await page.getByLabel('Credit note prefix').fill('c');

    await tab(page, 'Payments').click();
    await page.getByLabel('Largest cash-on-delivery order (₹)').fill(' 2500 ');

    await save(page).click();
    await expect(page.getByText('Settings saved')).toBeVisible();

    expect(saves).toHaveLength(1);
    expect(saves[0]).toEqual({
      name: 'Acme Stores Ltd',
      storefront_config: {
        store_name: 'Acme Stores Ltd',
        tagline: 'Better goods',
        description: 'We sell things',
        wording: { return_reasons: ['Arrived late', 'Other'], review_prompt: 'How did it cut?', chat_placeholder: null },
        // A detail left blank is sent as null, so that clearing one is saved.
        contact: { email: 'support@acme.test', phone: '+91 98765 43210', address: null },
        legal: {
          legal_entity_name: 'Acme Retail LLP',
          entity_structure: 'private_limited_company',
          registration_number: 'U74999MH2023PTC123456',
          gstin: '27ABCDE1234F1Z5',
          gst_exempt: false,
          registered_address: null,
          customer_support_email: 'care@acme.test',
          customer_support_phone: '+91 22 1234 5678',
          grievance_officer: {
            name: 'Asha Rao',
            designation: 'Consumer Grievance Redressal Officer',
            email: 'grievance@acme.test',
            phone: '+91 22 8765 4321',
            address: '2 Officer Lane, Mumbai',
          },
        },
      },
      business_settings: {
        shipping_flat_rate: 75.5,
        free_shipping_threshold: 0,
        // Not touched here, so sent back as it was loaded.
        remote_surcharge: BUSINESS.remote_surcharge,
        tax_rate: 0.05,
        prices_include_tax: false,
        gst_state: 'Karnataka',
        shipping_tax_method: 'highest_rate',
        invoice_prefix: 'INV2',
        credit_note_prefix: 'C',
        return_window_days: 12,
        standard_delivery_days: '1-2 days',
        remote_delivery_days: '',
        cod_enabled: true,
        cod_max_order_value: '2500',
        review_requests_enabled: true,
        order_notification_emails: ['x@acme.test', 'y@acme.test', 'z@acme.test'],
        unserviceable_pincodes: ['560002', '7441'],
      },
    });
  });

  test('a save really lands: a changed tagline is still there after a reload', async ({ page }) => {
    await openSettings(page);
    const original = await page.getByLabel('Tagline').inputValue();
    try {
      await page.getByLabel('Tagline').fill("Smith & Sons' tools");
      await save(page).click();
      await expect(page.getByText('Settings saved')).toBeVisible();

      await openSettings(page);
      await expect(page.getByLabel('Tagline')).toHaveValue("Smith & Sons' tools");
    } finally {
      // The API accepts a cookie-authenticated change only from the store's own page.
      const own = { Origin: new URL(page.url()).origin, 'X-Requested-With': 'XMLHttpRequest' };
      const restored = await page.request.patch('/api/v1/admin/storefront/config', {
        headers: own,
        data: { storefront_config: { tagline: original } },
      });
      expect(restored.ok()).toBe(true);
    }
  });

  test('a notification email that is not an address is refused on the Store details tab, before anything is sent', async ({ page }) => {
    const saves = await mockSettings(page);
    await openSettings(page, '?tab=shipping');
    await tab(page, 'Store details').click();

    await page.getByLabel('Order notification emails').fill('good@acme.test, nope');
    await expect(page.getByText('Not a valid email: nope')).toBeVisible();

    await tab(page, 'Payments').click();
    await save(page).click();

    await expect(page.getByText('Order notification emails: Not a valid email: nope', { exact: false }).first()).toBeVisible();
    await expect(tab(page, 'Store details')).toHaveAttribute('aria-selected', 'true');
    expect(saves).toHaveLength(0);
  });

  test('a blocked PIN that is not a PIN is refused on the Shipping tab, before anything is sent', async ({ page }) => {
    const saves = await mockSettings(page);
    await openSettings(page, '?tab=shipping');

    await page.getByLabel("PIN codes we can't deliver to").fill('560001, 0123, abc');
    await expect(page.getByText('Use 3 to 6 digits, not starting with 0: 0123, abc')).toBeVisible();

    await tab(page, 'Payments').click();
    await save(page).click();

    await expect(page.getByText("PIN codes we can't deliver to: Use 3 to 6 digits", { exact: false }).first()).toBeVisible();
    await expect(tab(page, 'Shipping & returns')).toHaveAttribute('aria-selected', 'true');
    expect(saves).toHaveLength(0);
  });
});

test.describe('store settings: shipping, tax, legal and publishing', () => {
  test.beforeEach(async ({ page }) => {
    await signIn(page, OWNER);
  });

  test('the shipping and return numbers can be cleared and retyped, and settle when left', async ({ page }) => {
    const saves = await mockSettings(page);
    await openSettings(page, '?tab=shipping');
    const rate = page.getByLabel('Shipping flat rate (₹)');
    const days = page.getByLabel('Return window (days)');

    // Clearing a box leaves it empty so the new number can be typed; it does not turn into 0.
    await rate.fill('');
    await expect(rate).toHaveValue('');
    await rate.pressSequentially('45');
    await expect(rate).toHaveValue('45');

    // Leaving an empty box puts back the number it had; leaving a number above the limit uses the limit.
    await days.fill('');
    await expect(days).toHaveValue('');
    await rate.focus();
    await expect(days).toHaveValue('10');
    await days.fill('200');
    await rate.focus();
    await expect(days).toHaveValue('90');

    // Zero is a real answer (free shipping, no returns), and is kept.
    await days.fill('0');
    await rate.focus();
    await expect(days).toHaveValue('0');

    await save(page).click();
    await expect.poll(() => saves.length).toBe(1);
    expect(saves[0]).toMatchObject({ business_settings: { shipping_flat_rate: 45, return_window_days: 0 } });
  });

  test('a save the server refuses shows its sentence and keeps what was typed', async ({ page }) => {
    await mockSettings(page);
    await failRequest(page, '/admin/storefront/config', 422, 'Contact email must be a valid email address', 'PATCH');
    await openSettings(page);

    await page.getByLabel('Tagline').fill('Typed and refused');
    await save(page).click();

    await expect(page.getByText('Contact email must be a valid email address')).toBeVisible();
    await expect(page.getByLabel('Tagline')).toHaveValue('Typed and refused');
    await expect(save(page)).toBeEnabled();
  });

  test.describe('GST and invoicing', () => {
    test('the state comes from the GSTIN, read-only, when none was typed', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.business_settings.gst_state = '';
        data.tax_registration = { ...data.tax_registration, source: 'gstin', seller_state: 'Gujarat', gstin_state: 'Gujarat' };
      });
      await openSettings(page, '?tab=legal');

      await expect(page.getByText('Taken from your GSTIN. Change the GSTIN to change it.')).toBeVisible();
      await expect(page.getByText('Gujarat')).toBeVisible();
      await expect(page.getByLabel('GST registration state')).toHaveCount(0);
    });

    test('with no state and no GSTIN, checkout is flagged as blocked unless the store is exempt', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.business_settings.gst_state = '';
        data.storefront_config.legal.gstin = '';
        data.tax_registration = { ...data.tax_registration, status: 'missing', source: null, seller_state: null };
      });
      await openSettings(page, '?tab=legal');

      const blocked = page.getByRole('alert').filter({ hasText: 'Checkout is blocked until you set your GST registration state or GSTIN' });
      await expect(blocked).toBeVisible();
      await expect(page.getByText('Needed when you have no GSTIN.')).toBeVisible();

      await page.getByLabel('GST registration state').fill('Kerala');
      await expect(blocked).toBeHidden();
      await page.getByLabel('GST registration state').fill('');
      await expect(blocked).toBeVisible();
      await page.getByLabel('Business is exempt from GST registration').check();
      await expect(blocked).toBeHidden();
      await expect(page.getByLabel('Goods and Services Tax Identification Number (GSTIN)')).toHaveCount(0);
    });

    test('prices that exclude GST are flagged, and a rate that is no longer official stays selectable', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.business_settings.tax_rate = 0.12;
      });
      await openSettings(page, '?tab=legal');

      await expect(page.getByLabel('Default GST rate')).toHaveValue('0.12');
      await expect(page.getByRole('option', { name: '12% (current value; no longer an official rate, choose another)' })).toBeAttached();

      const warning = page.getByRole('alert').filter({ hasText: 'GST will be added on top of every product price' });
      await expect(warning).toBeHidden();
      await page.getByLabel('Product prices include GST').uncheck();
      await expect(warning).toBeVisible();
    });

    test('a number series with documents already issued is locked for the year', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.tax_registration = { ...data.tax_registration, locked_prefixes: ['invoice_prefix'] };
      });
      await openSettings(page, '?tab=legal');

      await expect(page.getByLabel('Invoice number prefix')).toBeDisabled();
      await expect(page.getByText('Locked for 2026-27: documents have already been issued in this series.', { exact: false })).toBeVisible();
      await expect(page.getByLabel('Credit note prefix')).toBeEnabled();
    });
  });

  test('the legal form follows the entity structure, and can copy the contact address', async ({ page }) => {
    await mockSettings(page);
    await openSettings(page, '?tab=legal');

    await expect(page.getByText('Mandatory for LLPs under Section 34')).toBeVisible();
    await page.getByLabel('Legal Entity Structure').selectOption('public_limited_company');
    await expect(page.getByLabel(/Corporate Identification Number/)).toBeVisible();
    await expect(page.getByText('Mandatory for incorporated companies under Section 128')).toBeVisible();
    await page.getByLabel('Legal Entity Structure').selectOption('sole_proprietorship');
    await expect(page.getByLabel(/Commercial Registration Identifier/)).toBeVisible();

    await page.getByLabel('Registered Office Address').fill('');
    await page.getByRole('button', { name: 'Copy from Contact Address' }).click();
    await expect(page.getByLabel('Registered Office Address')).toHaveValue('12 MG Road, Mumbai');
  });

  test('the cash-on-delivery limit can only be edited while cash on delivery is offered', async ({ page }) => {
    await mockSettings(page);
    await openSettings(page, '?tab=payments');

    await expect(page.getByLabel('Largest cash-on-delivery order (₹)')).toBeEnabled();
    await page.getByLabel(/Offer cash on delivery/).uncheck();
    await expect(page.getByLabel('Largest cash-on-delivery order (₹)')).toBeDisabled();
  });

  test.describe('publishing', () => {
    test('a draft store is published from Store status', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.organization.status = 'draft';
      });
      const posts = await mockStatusChange(page, 'publish', 'Store is live');
      await openSettings(page, '?tab=status');

      await expect(page.getByText('Draft', { exact: true })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Your store is in draft' })).toBeVisible();
      await page.getByRole('button', { name: 'Publish store' }).click();

      await expect(page.getByText('Store is live')).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Your store is published' })).toBeVisible();
      await expect(page.getByText('Published', { exact: true })).toBeVisible();
      expect(posts).toHaveLength(1);
    });

    test('publishing waits for the legal details, and takes the owner to them', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.organization.status = 'draft';
        data.storefront_config.legal.grievance_officer.name = '';
      });
      const posts = await mockStatusChange(page, 'publish', 'Store is live');
      await openSettings(page, '?tab=status');

      await page.getByRole('button', { name: 'Publish store' }).click();

      await expect(page.getByText('Complete your legal details (Legal & tax tab) before publishing.')).toBeVisible();
      await expect(tab(page, 'Legal & tax')).toHaveAttribute('aria-selected', 'true');
      expect(posts).toHaveLength(0);
    });

    test('an owner whose email is not verified cannot publish, and is told why', async ({ page }) => {
      await unverifiedOwner(page);
      await mockSettings(page, (data) => {
        data.organization.status = 'draft';
      });
      await openSettings(page, '?tab=status');

      await expect(page.getByText('Verify your email address to publish.')).toBeVisible();
      await expect(page.getByRole('button', { name: 'Publish store' })).toBeDisabled();
    });

    test('returning to draft asks first, and does nothing until confirmed', async ({ page }) => {
      await mockSettings(page);
      const posts = await mockStatusChange(page, 'unpublish', 'Back to draft');
      await openSettings(page, '?tab=status');

      await page.getByRole('button', { name: 'Return to draft' }).click();
      await expect(page.getByRole('heading', { name: 'Return Storefront to Draft?' })).toBeVisible();
      await page.getByRole('button', { name: 'Cancel' }).click();
      await expect(page.getByRole('heading', { name: 'Return Storefront to Draft?' })).toBeHidden();
      expect(posts).toHaveLength(0);

      await page.getByRole('button', { name: 'Return to draft' }).click();
      await page.getByRole('button', { name: 'Confirm Return to Draft' }).click();
      await expect(page.getByRole('heading', { name: 'Return Storefront to Draft?' })).toBeHidden();
      await expect(page.getByText('Back to draft')).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Your store is in draft' })).toBeVisible();
      expect(posts).toHaveLength(1);
    });

    test('a refused publish shows the server sentence', async ({ page }) => {
      await mockSettings(page, (data) => {
        data.organization.status = 'draft';
      });
      await failRequest(page, '/admin/storefront/publish', 422, 'Set your GST registration state first', 'POST');
      await openSettings(page, '?tab=status');

      await page.getByRole('button', { name: 'Publish store' }).click();

      await expect(page.getByText('Set your GST registration state first')).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Your store is in draft' })).toBeVisible();
    });
  });

  test('the page says so when the settings cannot be loaded', async ({ page }) => {
    await failRequest(page, '/admin/storefront/config', 500, 'Settings are down', 'GET');
    await open(page, '/admin/settings');

    await expect(page.getByText('Settings are down')).toBeVisible();
  });
});
