import Input from '../../ui/Input';
import { MAX_UNSERVICEABLE_PINCODES, pinListError } from '../../../utils/pinList';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<StoreSettingsState, 'businessSettings' | 'setBusinessSettings' | 'blockedPins' | 'setBlockedPins'>;
}

/** Shipping & returns: the rates, the return window, delivery times and the PIN codes we don't deliver to. */
export default function ShippingTab({ settings }: Props) {
  const { businessSettings, setBusinessSettings, blockedPins, setBlockedPins } = settings;
  return (
    <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
      <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Shipping & returns</h2>
      <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div>
          <Input
            type="number"
            label="Shipping flat rate (₹)"
            value={businessSettings.shipping_flat_rate}
            onChange={(e) =>
              setBusinessSettings({ ...businessSettings, shipping_flat_rate: parseFloat(e.target.value) || 0 })
            }
            min={0}
            step={1}
          />
        </div>
        <div>
          <Input
            type="number"
            label="Free shipping above (₹)"
            value={businessSettings.free_shipping_threshold}
            onChange={(e) =>
              setBusinessSettings({ ...businessSettings, free_shipping_threshold: parseFloat(e.target.value) || 0 })
            }
            min={0}
            step={1}
          />
        </div>
        <div>
          <Input
            type="number"
            label="Return window (days)"
            value={businessSettings.return_window_days}
            onChange={(e) =>
              setBusinessSettings({ ...businessSettings, return_window_days: parseInt(e.target.value, 10) || 0 })
            }
            min={0}
            max={90}
            step={1}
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
          className="w-full px-3.5 py-2.5 text-sm rounded-xl border border-neutral-300 bg-white focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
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
