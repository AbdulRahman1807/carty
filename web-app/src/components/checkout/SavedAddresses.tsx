import { AlertTriangle, Plus } from 'lucide-react';
import { getFlagEmoji } from '../../utils/flags';
import type { Address } from '../../services/addressService';

/** The customer's saved delivery addresses to choose from, or the way back to them from typing a new one. */
export default function SavedAddresses({ addresses, selectedAddressId, useNewAddress, onSelect, onChooseNew }: {
  addresses: Address[];
  selectedAddressId: number | null;
  useNewAddress: boolean;
  onSelect: (address: Address) => void;
  onChooseNew: () => void;
}) {
  return (
    <div className="space-y-3 pb-6 border-b border-gray-100">
      <div className="flex items-center justify-between">
        <label className="text-xs font-bold text-gray-700 uppercase tracking-wider">
          Saved Delivery Addresses
        </label>
        {!useNewAddress ? (
          <button
            type="button"
            onClick={onChooseNew}
            className="inline-flex items-center gap-1 text-xs text-indigo-600 hover:text-indigo-700 font-semibold"
          >
            <Plus className="w-3.5 h-3.5" /> Enter a new address
          </button>
        ) : (
          <button
            type="button"
            onClick={() => {
              const def = addresses.find(a => a.is_default) || addresses[0];
              onSelect(def);
            }}
            className="text-xs text-indigo-600 hover:text-indigo-700 font-semibold"
          >
            Use a saved address
          </button>
        )}
      </div>

      {!useNewAddress && (
        <div className="grid sm:grid-cols-2 gap-3" role="radiogroup" aria-label="Saved delivery addresses">
          {addresses.map((addr) => {
            const isSelected = selectedAddressId === addr.id;
            const isDeliveryAllowed = addr.country.toUpperCase() === 'IN';
            return (
              <label
                key={addr.id}
                className={`block has-focus-visible:outline-2 has-focus-visible:outline-indigo-600 p-4 rounded-xl border text-left cursor-pointer transition-all ${
                  isSelected
                    ? 'border-indigo-600 bg-indigo-50/40 shadow-xs ring-1 ring-indigo-600'
                    : 'border-gray-200 hover:border-gray-300 bg-white'
                }`}
              >
                <input type="radio" name="saved-address" className="sr-only" checked={isSelected} onChange={() => onSelect(addr)} />
                <div className="flex items-start justify-between gap-2 mb-1.5">
                  <div className="flex items-center gap-1.5 truncate">
                    <span className="text-base" role="img" aria-label={addr.country}>
                      {getFlagEmoji(addr.country)}
                    </span>
                    <span className="font-bold text-sm text-gray-900 truncate">
                      {addr.full_name}
                    </span>
                  </div>
                  {addr.is_default && (
                    <span className="px-1.5 py-0.5 rounded text-[10px] font-bold uppercase bg-indigo-100 text-indigo-700">
                      Default
                    </span>
                  )}
                </div>
                <p className="text-xs text-gray-600 truncate">{addr.address_line_1}</p>
                <p className="text-xs text-gray-600 truncate">
                  {[addr.city, addr.state].filter(Boolean).join(', ')} {addr.postal_code}
                </p>
                <p className="text-xs text-gray-500 mt-1 font-mono">{addr.phone_number}</p>
                {!isDeliveryAllowed && (
                  <div className="mt-2 inline-flex items-center gap-1 text-[11px] font-medium text-amber-700 bg-amber-50 px-2 py-0.5 rounded">
                    <AlertTriangle className="w-3 h-3 text-amber-600" /> Shipping not available to {addr.country}
                  </div>
                )}
              </label>
            );
          })}
        </div>
      )}
    </div>
  );
}
