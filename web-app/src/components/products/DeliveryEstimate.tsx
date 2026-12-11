import { useEffect, useState } from 'react';
import { MapPin } from 'lucide-react';
import { addressMetadataService, type DeliveryEstimate as Estimate } from '../../services/addressMetadataService';

const STORAGE_KEY = 'delivery_pin';

/** "Deliver to" box for the product page: a PIN in, a delivery time (or "we don't deliver there") out. */
export default function DeliveryEstimate() {
  const [pin, setPin] = useState('');
  const [estimate, setEstimate] = useState<Estimate | null>(null);
  const [failed, setFailed] = useState(false);
  const [checking, setChecking] = useState(false);

  const check = async (value: string) => {
    setChecking(true);
    setFailed(false);
    const result = await addressMetadataService.deliveryEstimate(value);
    setEstimate(result);
    setFailed(!result);
    setChecking(false);
    if (result?.serviceable) {
      try {
        localStorage.setItem(STORAGE_KEY, value);
      } catch {
        // Storage blocked: the PIN just isn't remembered.
      }
    }
  };

  // Check the PIN used last time, if any. Reading storage waits for the browser so the server-rendered page matches.
  useEffect(() => {
    let saved: string | null = null;
    try {
      saved = localStorage.getItem(STORAGE_KEY);
    } catch {
      // Storage blocked: nothing remembered.
    }
    if (saved && /^[1-9]\d{5}$/.test(saved)) {
      setPin(saved);
      void check(saved);
    }
  }, []);

  const valid = /^[1-9]\d{5}$/.test(pin);

  return (
    <form
      className="border-t border-gray-100 pt-5"
      onSubmit={(e) => {
        e.preventDefault();
        if (valid) void check(pin);
      }}
    >
      <label htmlFor="delivery-pin" className="flex items-center gap-1.5 text-sm font-bold text-gray-700 mb-2">
        <MapPin className="w-4 h-4 text-indigo-500" /> Check delivery
      </label>
      <div className="flex gap-2">
        <input
          id="delivery-pin"
          inputMode="numeric"
          autoComplete="postal-code"
          maxLength={6}
          placeholder="Enter 6-digit PIN code"
          value={pin}
          onChange={(e) => setPin(e.target.value.replace(/\D/g, ''))}
          className="flex-1 h-10 px-3 text-sm border border-gray-200 rounded-xl focus:outline-none focus:border-indigo-400"
        />
        <button
          type="submit"
          disabled={!valid || checking}
          className="h-10 px-4 text-sm font-bold text-indigo-700 border border-indigo-200 rounded-xl hover:bg-indigo-50 disabled:opacity-50 disabled:cursor-not-allowed"
        >
          Check
        </button>
      </div>
      <div aria-live="polite" className="mt-2 text-sm">
        {failed && <p className="text-gray-500">Couldn't check right now. The delivery time is shown at checkout.</p>}
        {estimate && estimate.serviceable && (
          <p className="text-emerald-700">
            Usually delivered to {[estimate.city, estimate.state].filter(Boolean).join(', ') || estimate.pin} in {estimate.delivery_days}. This is an estimate, not a guarantee.
          </p>
        )}
        {estimate && !estimate.serviceable && <p className="text-red-600">{estimate.message ?? "We can't deliver to this PIN code."}</p>}
      </div>
    </form>
  );
}
