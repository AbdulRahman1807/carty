import { Lock } from 'lucide-react';
import Input from '../../ui/Input';
import { GST_RATES } from '../../../lib/storeSettings';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<StoreSettingsState, 'legal' | 'businessSettings' | 'setBusinessSettings' | 'taxRegistration'>;
}

/** Legal & tax: the store's GST state, default rate, how prices and shipping are taxed, and the invoice number series. */
export default function GstInvoicingCard({ settings }: Props) {
  const { legal, businessSettings, setBusinessSettings, taxRegistration } = settings;
  return (
    <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
      <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">GST & invoicing</h2>
      <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div>
          {taxRegistration?.source === 'gstin' && !businessSettings.gst_state?.trim() ? (
            <div>
              <span className="block text-sm font-medium text-neutral-700 mb-1.5">GST registration state</span>
              <div className="flex items-center gap-2 rounded-xl border border-neutral-200 bg-neutral-50 px-4 py-2.5 text-sm text-neutral-800">
                <Lock className="w-3.5 h-3.5 text-neutral-400" />
                {taxRegistration.seller_state}
              </div>
              <p className="text-xs text-neutral-500 mt-1">Taken from your GSTIN. Change the GSTIN to change it.</p>
            </div>
          ) : (
            <div>
              <Input
                label="GST registration state"
                value={businessSettings.gst_state}
                onChange={(e) => setBusinessSettings({ ...businessSettings, gst_state: e.target.value })}
                placeholder="e.g. Karnataka"
              />
              <p className="text-xs text-neutral-500 mt-1">
                {legal.gstin?.trim()
                  ? 'Must match your GSTIN. Leave empty to use the GSTIN\'s state.'
                  : 'Needed when you have no GSTIN. Same-state orders show CGST + SGST; other states show IGST.'}
              </p>
            </div>
          )}
          {!legal.gst_exempt && !businessSettings.gst_state?.trim() && !legal.gstin?.trim() && (
            <p className="text-xs text-red-600 mt-1" role="alert">
              Checkout is blocked until you set your GST registration state or GSTIN (or mark the store GST-exempt).
            </p>
          )}
        </div>
        <div>
          <label className="block text-sm font-medium text-neutral-700 mb-1.5" htmlFor="default-gst-rate">Default GST rate</label>
          <select
            id="default-gst-rate"
            value={String(businessSettings.tax_rate)}
            onChange={(e) => setBusinessSettings({ ...businessSettings, tax_rate: Number(e.target.value) })}
            className="w-full rounded-xl border border-neutral-300 bg-white px-4 py-2.5 text-sm"
          >
            {GST_RATES.map(([rate, label]) => (
              <option key={rate} value={String(rate)}>{label}</option>
            ))}
            {!GST_RATES.some(([rate]) => rate === Number(businessSettings.tax_rate)) && (
              <option value={String(businessSettings.tax_rate)}>
                {`${Number(businessSettings.tax_rate) * 100}% (current value; no longer an official rate, choose another)`}
              </option>
            )}
          </select>
          <p className="text-xs text-neutral-500 mt-1">Used for products without their own GST rate. Each product's rate depends on its HSN code; confirm with your CA.</p>
        </div>
        <div>
          <label className="flex items-center gap-2 text-sm font-medium text-neutral-800 mt-6">
            <input
              type="checkbox"
              checked={businessSettings.prices_include_tax}
              onChange={(e) =>
                setBusinessSettings({ ...businessSettings, prices_include_tax: e.target.checked })
              }
            />
            Product prices include GST
          </label>
          <p className="text-xs text-neutral-500 mt-1">Required for Indian consumer (B2C) stores. Untick only for B2B price lists.</p>
          {!businessSettings.prices_include_tax && (
            <p className="text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded-lg px-3 py-2 mt-2" role="alert">
              GST will be added on top of every product price, so customers pay more than the listed price. Prices shown to
              consumers in India must include all taxes, so only do this for a business-to-business (B2B) store.
            </p>
          )}
        </div>
        <div>
          <label className="block text-sm font-medium text-neutral-800 mb-1" htmlFor="shipping-tax-method">GST on shipping (mixed-rate carts)</label>
          <select
            id="shipping-tax-method"
            value={businessSettings.shipping_tax_method}
            onChange={(e) =>
              setBusinessSettings({ ...businessSettings, shipping_tax_method: e.target.value })
            }
            className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
          >
            <option value="highest_rate">Highest item rate (conservative)</option>
            <option value="proportional">Split across items by value</option>
          </select>
          <p className="text-xs text-neutral-500 mt-1">Confirm the right treatment with your tax advisor.</p>
        </div>
        {([
          ['invoice_prefix', 'Invoice number prefix', 'INV', 'Invoices are numbered like INV/26-27/000001 and restart each April.'],
          ['credit_note_prefix', 'Credit note prefix', 'CN', 'Credit notes for refunds are numbered like CN/26-27/0000001.'],
        ] as const).map(([key, label, placeholder, help]) => {
          const locked = Boolean(taxRegistration?.locked_prefixes.includes(key));
          return (
            <div key={key}>
              <Input
                label={label}
                value={businessSettings[key]}
                disabled={locked}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, [key]: e.target.value.replace(/[^A-Za-z0-9]/g, '').slice(0, 4).toUpperCase() })
                }
                placeholder={placeholder}
              />
              <p className="text-xs text-neutral-500 mt-1">
                {locked
                  ? `Locked for ${taxRegistration?.fiscal_year}: documents have already been issued in this series. It can change from 1 April.`
                  : help}
              </p>
            </div>
          );
        })}
      </div>
    </div>
  );
}
