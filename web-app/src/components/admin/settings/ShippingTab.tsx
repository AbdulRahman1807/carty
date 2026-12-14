import Input from '../../ui/Input';
import { useNumberDraft } from '../../../hooks/useNumberDraft';
import { MAX_UNSERVICEABLE_PINCODES, pinListError } from '../../../utils/pinList';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<StoreSettingsState, 'businessSettings' | 'setBusinessSettings' | 'blockedPins' | 'setBlockedPins'>;
}

/** Shipping & returns: the rates, the return window, delivery times and the PIN codes we don't deliver to. */
export default function ShippingTab({ settings }: Props) {
  const { businessSettings, setBusinessSettings, blockedPins, setBlockedPins } = settings;
  const flatRate = useNumberDraft(businessSettings.shipping_flat_rate, (value) => setBusinessSettings({ ...businessSettings, shipping_flat_rate: value }), { min: 0 });
  const freeAbove = useNumberDraft(businessSettings.free_shipping_threshold, (value) => setBusinessSettings({ ...businessSettings, free_shipping_threshold: value }), { min: 0 });
  const remoteSurcharge = useNumberDraft(businessSettings.remote_surcharge, (value) => setBusinessSettings({ ...businessSettings, remote_surcharge: value }), { min: 0 });
  const returnWindow = useNumberDraft(businessSettings.return_window_days, (value) => setBusinessSettings({ ...businessSettings, return_window_days: value }), { min: 0, max: 90, integer: true });
  return (
    <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-6">
      <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Shipping & returns</h2>
      <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div>
          <Input
            type="number"
            label="Shipping flat rate (₹)"
            {...flatRate}
            min={0}
            step={1}
          />
        </div>
        <div>
          <Input
            type="number"
            label="Free shipping above (₹)"
            {...freeAbove}
            min={0}
            step={1}
            helperText="0 turns free shipping off."
          />
        </div>
        <div>
          <Input
            type="number"
            label="Remote-area surcharge (₹)"
            {...remoteSurcharge}
            min={0}
            step="any"
            helperText="Added for Andaman and Nicobar Islands, Ladakh and Lakshadweep, unless shipping is free. 0 for none."
          />
        </div>
        <div>
          <Input
            type="number"
            label="Return window (days)"
            {...returnWindow}
            min={0}
            max={90}
            step={1}
            helperText="0 means the store takes no returns."
          />
        </div>
        <div>
          <Input
            label="Standard delivery time"
            value={businessSettings.standard_delivery_days}
            onChange={(e) => setBusinessSettings({ ...businessSettings, standard_delivery_days: e.target.value })}
            placeholder="3-5 business days"
            maxLength={40}
            helperText="Shown on product pages and at checkout. Leave empty to use 3-5 business days."
          />
        </div>
        <div>
          <Input
            label="Remote-area delivery time"
            value={businessSettings.remote_delivery_days}
            onChange={(e) => setBusinessSettings({ ...businessSettings, remote_delivery_days: e.target.value })}
            placeholder="5-8 business days"
            maxLength={40}
            helperText="For Andaman and Nicobar Islands, Ladakh and Lakshadweep. Leave empty to use 5-8 business days."
          />
        </div>
      </div>
      <div>
        <label htmlFor="blocked-pins" className="block text-xs font-semibold text-neutral-700 mb-1.5">
          PIN codes we can't deliver to
        </label>
        <textarea
          id="blocked-pins"
          rows={3}
          value={blockedPins}
          onChange={(e) => setBlockedPins(e.target.value)}
          placeholder="560001, 7440"
          className="w-full px-3.5 py-2.5 text-sm rounded-xl border border-neutral-300 bg-white focus:outline-hidden focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
        />
        {pinListError(blockedPins) ? (
          <p className="text-xs text-red-600 mt-1">{pinListError(blockedPins)}</p>
        ) : (
          <p className="text-xs text-neutral-400 mt-1">
            You deliver everywhere in India except these. Enter a full 6-digit PIN, or the first 3 to 5 digits to rule out a whole area (7440 covers 744000 to 744099). Separate with commas or new lines. Up to {MAX_UNSERVICEABLE_PINCODES}. Customers see "we can't deliver here" on the product page and can't check out to these PINs.
          </p>
        )}
      </div>
    </div>
  );
}
