// web-app/tests/adminOrderGstDetails.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { gstSummary, includedGstNote } from '../src/utils/tax.ts';

const order = (taxDetails) => ({ pricing_details: { tax_details: taxDetails } });

describe('Admin order GST summary', () => {
  test('inter-state order shows IGST only', () => {
    const s = gstSummary(order({
      regime: 'GST', inclusive: true, supply_type: 'inter_state', seller_state: 'Maharashtra',
      place_of_supply: 'Tamil Nadu', taxable_amount: 296.6, tax_amount: 53.39,
      components: { cgst: 0, sgst: 0, igst: 53.39 }, warnings: [],
    }));
    assert.equal(s.supplyTypeLabel, 'Inter-state (IGST)');
    assert.equal(s.sellerState, 'Maharashtra');
    assert.equal(s.placeOfSupply, 'Tamil Nadu');
    assert.deepEqual(s.components, [{ label: 'IGST', amount: 53.39 }]);
    assert.equal(s.inclusive, true);
    assert.deepEqual(s.notices, []);
  });

  test('intra-state order shows CGST and SGST', () => {
    const s = gstSummary(order({
      regime: 'GST', supply_type: 'intra_state', components: { cgst: 9, sgst: 9, igst: 0 }, tax_amount: 18,
    }));
    assert.deepEqual(s.components.map((c) => c.label), ['CGST', 'SGST']);
  });

  test('unsplit tax is labelled as not split, with the reason', () => {
    const s = gstSummary(order({
      regime: 'GST', supply_type: 'unknown', components: { cgst: 0, sgst: 0, igst: 0, unsplit: 18 },
      warnings: ['seller_state_unknown'],
    }));
    assert.equal(s.supplyType, 'unknown');
    assert.deepEqual(s.components, [{ label: 'GST (not split)', amount: 18 }]);
    assert.equal(s.notices[0].severity, 'warning');
    assert.match(s.notices[0].message, /registration state was not set/);
  });

  test('PIN mismatch warning names the PIN, the listed states and the selected state', () => {
    const s = gstSummary(order({
      regime: 'GST', supply_type: 'inter_state', place_of_supply: 'Karnataka', components: { igst: 18 },
      warnings: ['place_of_supply_pin_mismatch'],
      pin_state_check: { pin: '641023', listed_states: ['Tamil Nadu'] },
    }));
    assert.equal(s.notices.length, 1);
    assert.match(s.notices[0].message, /PIN 641023 under Tamil Nadu, but the customer selected Karnataka/);
  });

  test('unknown warning codes are still shown rather than dropped', () => {
    const s = gstSummary(order({ regime: 'GST', supply_type: 'inter_state', warnings: ['some_new_flag'] }));
    assert.equal(s.notices[0].message, 'some new flag');
  });

  test('accepts pricing_details as a JSON string', () => {
    const s = gstSummary({ pricing_details: JSON.stringify({ tax_details: { regime: 'GST', supply_type: 'export' } }) });
    assert.equal(s.supplyType, 'export');
  });

  test('orders without a GST breakdown return null', () => {
    assert.equal(gstSummary({}), null);
    assert.equal(gstSummary({ pricing_details: { tax_details: { regime: 'VAT' } } }), null);
    assert.equal(gstSummary({ pricing_details: 'not json' }), null);
    assert.equal(gstSummary(null), null);
  });
});

describe('OrderGstDetails component (server-rendered)', async () => {
  const React = (await import('react')).default;
  const { renderToStaticMarkup } = await import('react-dom/server');
  // tsx compiles JSX with the classic runtime (Vite uses the automatic one), so expose React.
  globalThis.React = React;
  const { default: OrderGstDetails } = await import('../src/components/orders/OrderGstDetails.tsx');
  const render = (o) => renderToStaticMarkup(React.createElement(OrderGstDetails, { order: o }));

  // Serialized fields of the real Razorpay test-mode order ORD-1794220141-B8B166 (2026-11-09).
  const liveOrder = {
    invoice_number: 'INV/26-27/000001',
    invoiced_at: '2026-11-09 10:30:00 UTC',
    pricing_details: { tax_details: {
      regime: 'GST', inclusive: true, supply_type: 'inter_state', seller_state: 'Maharashtra',
      place_of_supply: 'Tamil Nadu', taxable_amount: 296.6, tax_amount: 53.39,
      components: { cgst: 0, igst: 53.39, sgst: 0 }, warnings: [],
    } },
    credit_notes: [],
  };

  test('renders invoice, supply type, states and IGST for the live order', () => {
    const html = render(liveOrder);
    for (const text of ['INV/26-27/000001', '9 Nov 2026', 'Inter-state (IGST)', 'Maharashtra', 'Tamil Nadu', '₹296.60', 'IGST', '₹53.39', 'included in prices']) {
      assert.ok(html.includes(text), `missing ${text}`);
    }
    assert.ok(!html.includes('CGST'));
    assert.ok(!html.includes('role="alert"'), 'no warnings on a clean order');
  });

  test('renders the PIN mismatch warning and credit notes', () => {
    const html = render({
      ...liveOrder,
      pricing_details: { tax_details: { ...liveOrder.pricing_details.tax_details, place_of_supply: 'Karnataka',
        warnings: ['place_of_supply_pin_mismatch'], pin_state_check: { pin: '641023', listed_states: ['Tamil Nadu'] } } },
      credit_notes: [{ id: 1, credit_note_number: 'CN/26-27/0000001', issued_at: '2026-11-09T11:00:00Z', original_invoice_number: 'INV/26-27/000001',
        amount: '1.0', taxable_value: '0.85', tax_amount: '0.15', cgst: '0', sgst: '0', igst: '0.15' }],
    });
    assert.ok(html.includes('role="alert"'));
    assert.ok(html.includes('PIN 641023 under Tamil Nadu, but the customer selected Karnataka'));
    assert.ok(html.includes('CN/26-27/0000001'));
    assert.ok(html.includes('GST reversed ₹0.15'));
    assert.ok(html.includes('IGST ₹0.15'));
  });

  test('renders nothing for an order with no GST data, invoice or credit notes', () => {
    assert.equal(render({ pricing_details: {} }), '');
  });

  test('unpaid order shows that no invoice has been issued yet', () => {
    const html = render({ ...liveOrder, invoice_number: null, invoiced_at: null });
    assert.ok(html.includes('Not issued'));
  });
});

describe('Included GST note', () => {
  test('formats the included amount in rupees with paise', () => {
    assert.equal(includedGstNote(30.51), 'Includes ₹30.51 GST');
    assert.equal(includedGstNote('53.4'), 'Includes ₹53.40 GST');
    assert.equal(includedGstNote(123456.789), 'Includes ₹1,23,456.79 GST');
    assert.equal(includedGstNote(null), 'Includes ₹0.00 GST');
  });
});
