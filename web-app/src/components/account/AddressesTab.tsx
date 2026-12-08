import { MapPin, Plus } from 'lucide-react';
import type { Address } from '../../services/addressService';
import AddressCard from './AddressCard';

/** The Addresses tab: the customer's saved delivery addresses. */
export default function AddressesTab({ addresses, loading, deletingId, onAdd, onEdit, onSetDefault, onDelete }: {
  addresses: Address[];
  loading: boolean;
  deletingId: number | null;
  onAdd: () => void;
  onEdit: (address: Address) => void;
  onSetDefault: (id: number) => void;
  onDelete: (id: number) => void;
}) {
  return (
    <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
      <div className="px-6 sm:px-8 py-8 border-b border-neutral-100 bg-neutral-50/50 flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h2 className="text-2xl font-display font-bold text-neutral-900">Saved Addresses</h2>
          <p className="text-sm text-neutral-500 mt-1">
            Manage your domestic and international delivery addresses
          </p>
        </div>
        <button
          type="button"
          onClick={onAdd}
          className="inline-flex items-center gap-2 px-5 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-2xl transition-all shadow-sm shadow-indigo-200"
        >
          <Plus className="w-4 h-4" /> Add New Address
        </button>
      </div>

      <div className="p-6 sm:p-8">
        {loading ? (
          <div className="grid sm:grid-cols-2 gap-6">
            {[1, 2].map((i) => (
              <div key={i} className="h-44 bg-neutral-100 rounded-2xl animate-pulse" />
            ))}
          </div>
        ) : addresses.length === 0 ? (
          <div className="text-center py-12">
            <div className="w-16 h-16 bg-neutral-100 text-neutral-400 rounded-3xl flex items-center justify-center mx-auto mb-4">
              <MapPin className="w-8 h-8" />
            </div>
            <h3 className="text-lg font-bold text-neutral-900 mb-1">No Saved Addresses</h3>
            <p className="text-sm text-neutral-500 max-w-sm mx-auto mb-6">
              You have not saved any delivery addresses yet. Add an address to speed up future checkout!
            </p>
            <button
              type="button"
              onClick={onAdd}
              className="inline-flex items-center gap-2 px-5 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-2xl transition-all shadow-sm shadow-indigo-200"
            >
              <Plus className="w-4 h-4" /> Add Address
            </button>
          </div>
        ) : (
          <div className="grid sm:grid-cols-2 gap-6">
        {addresses.map((addr) => (
          <AddressCard
            key={addr.id}
            addr={addr}
            isDeleting={deletingId === addr.id}
            onSetDefault={() => onSetDefault(addr.id)}
            onEdit={() => onEdit(addr)}
            onDelete={() => onDelete(addr.id)}
          />
        ))}
          </div>
        )}
      </div>
    </div>
  );
}
