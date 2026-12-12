import { useState, useSyncExternalStore } from 'react';
import { keepPreviousData, useQuery } from '@tanstack/react-query';
import { MapPin } from 'lucide-react';
import { addressMetadataService } from '../../services/addressMetadataService';

const STORAGE_KEY = 'delivery_pin';
const PIN = /^[1-9]\d{5}$/;

// The PIN used last time, if it was a real one. Browser-only: the server-rendered page has none.
const readSavedPin = (): string | null => {
  try {
    const saved = localStorage.getItem(STORAGE_KEY);
    return saved && PIN.test(saved) ? saved : null;
  } catch {
    return null; // Storage blocked: nothing remembered.
  }
};
const noSubscription = () => () => {};

/** "Deliver to" box for the product page: a PIN in, a delivery time (or "we don't deliver there") out. */
export default function DeliveryEstimate() {
  const savedPin = useSyncExternalStore(noSubscription, readSavedPin, () => null);
  // What is typed, and the PIN last checked; until then, the PIN used last time, checked straight away.
  const [typedPin, setPin] = useState<string | null>(null);
  const [submittedPin, setSubmittedPin] = useState<string | null>(null);
  const pin = typedPin ?? savedPin ?? '';
  const checkedPin = submittedPin ?? savedPin;

  const { data: estimate, isFetching: checking, refetch } = useQuery({
    queryKey: ['delivery-estimate', checkedPin],
    queryFn: async () => {
      const result = await addressMetadataService.deliveryEstimate(checkedPin!);
      if (result?.serviceable) {
        try {
          localStorage.setItem(STORAGE_KEY, checkedPin!);
        } catch {
          // Storage blocked: the PIN just isn't remembered.
        }
      }
      return result;
    },
    enabled: Boolean(checkedPin),
    placeholderData: keepPreviousData,
  });
  const failed = estimate === null && !checking;

  const check = (value: string) => {
    if (value === checkedPin) void refetch();
    else setSubmittedPin(value);
  };

  const valid = PIN.test(pin);

  return (
    <form
      className="border-t border-gray-100 pt-5"
      onSubmit={(e) => {
        e.preventDefault();
        if (valid) check(pin);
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
          className="flex-1 h-10 px-3 text-sm border border-gray-200 rounded-xl focus:outline-hidden focus:border-indigo-400"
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
