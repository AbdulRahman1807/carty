import { Pencil, Trash2 } from 'lucide-react';
import type { Address } from '../../services/addressService';
import { getFlagEmoji } from '../../utils/flags';

/** One saved address, with what can be done to it. */
export default function AddressCard({ addr, isDeleting, onSetDefault, onEdit, onDelete }: {
  addr: Address;
  isDeleting: boolean;
  onSetDefault: () => void;
  onEdit: () => void;
  onDelete: () => void;
}) {
  const isIndia = (addr.country || 'IN').toUpperCase() === 'IN';
  return (
    <div
      key={addr.id}
      className={`rounded-2xl border p-5 flex flex-col justify-between transition-all ${
        addr.is_default
          ? 'border-indigo-600 bg-indigo-50/20 shadow-sm'
          : 'border-neutral-200 hover:border-neutral-300 bg-white'
      }`}
    >
      <div>
        <div className="flex items-start justify-between gap-2 mb-2">
          <div className="flex items-center gap-2">
            <span className="text-lg" role="img" aria-label={addr.country}>
              {getFlagEmoji(addr.country)}
            </span>
            <h4 className="font-bold text-base text-neutral-900">{addr.full_name}</h4>
          </div>
          {addr.is_default && (
            <span className="px-2.5 py-0.5 rounded-full text-xs font-bold uppercase tracking-wider bg-indigo-100 text-indigo-700">
              Default
            </span>
          )}
        </div>

        <div className="space-y-1 text-xs text-neutral-600 mt-2">
          <p className="font-medium text-neutral-800">{addr.address_line_1}</p>
          {addr.address_line_2 && <p>{addr.address_line_2}</p>}
          <p>
            {[addr.city, addr.state].filter(Boolean).join(', ')}{' '}
            <span className="font-mono">{addr.postal_code}</span>
          </p>
          <p className="font-medium text-neutral-700">
            {addr.country} {isIndia ? '· Domestic' : '· International'}
          </p>
          <p className="text-neutral-500 font-mono pt-1">📞 {addr.phone_number}</p>
        </div>
      </div>

      <div className="pt-4 mt-4 border-t border-neutral-100 flex items-center justify-between gap-2">
        <div>
          {!addr.is_default && (
            <button
              type="button"
              onClick={onSetDefault}
              className="text-xs font-semibold text-indigo-600 hover:text-indigo-700 transition-colors"
            >
              Set as default
            </button>
          )}
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={onEdit}
            className="p-1.5 text-neutral-500 hover:text-indigo-600 rounded-lg hover:bg-neutral-100 transition-colors"
            title="Edit address"
          >
            <Pencil className="w-4 h-4" />
          </button>
          <button
            type="button"
            disabled={isDeleting}
            onClick={onDelete}
            className="p-1.5 text-neutral-500 hover:text-red-600 rounded-lg hover:bg-neutral-100 transition-colors disabled:opacity-50"
            title="Delete address"
          >
            <Trash2 className="w-4 h-4" />
          </button>
        </div>
      </div>
    </div>
  );
}
