import Input from '../../ui/Input';
import PaymentSettings from '../PaymentSettings';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<StoreSettingsState, 'businessSettings' | 'setBusinessSettings'>;
}

/** Payments: cash on delivery, and the read-only Razorpay status (its keys are deployment configuration). */
export default function PaymentsTab({ settings }: Props) {
  const { businessSettings, setBusinessSettings } = settings;
  return (
    <div className="space-y-8">
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-5">
        <div className="border-b pb-3">
          <h2 className="text-lg font-bold text-neutral-900">Cash on delivery</h2>
          <p className="text-xs text-neutral-500 mt-1">
            Customers pay the courier in cash when the parcel arrives. Orders are confirmed when they're placed, and
            marked paid when you mark them delivered. If the courier brings a parcel back, mark it "Returned by courier"
            on the order.
          </p>
        </div>
        <label className="flex items-center gap-3 text-sm font-medium text-neutral-800">
          <input
            type="checkbox"
            checked={businessSettings.cod_enabled}
            onChange={(e) => setBusinessSettings({ ...businessSettings, cod_enabled: e.target.checked })}
            className="h-4 w-4 rounded border-neutral-300"
          />
          Offer cash on delivery at checkout (deliveries in India)
        </label>
        <div className="max-w-xs">
          <Input
            type="number"
            label="Largest cash-on-delivery order (₹)"
            value={businessSettings.cod_max_order_value}
            onChange={(e) => setBusinessSettings({ ...businessSettings, cod_max_order_value: e.target.value })}
            min={1}
            step={1}
            disabled={!businessSettings.cod_enabled}
            helperText="Orders above this must be paid online. Leave empty for no limit."
          />
        </div>
      </div>
      <PaymentSettings />
    </div>
  );
}
