import { useCallback, useEffect, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { addressService, type Address, type AddressPayload } from '../services/addressService';
import { apiErrorMessage } from '../utils/apiError';

/**
 * The customer's saved addresses for the account page: read each time the Addresses tab opens
 * (`isActive`), changed one at a time, and the form for adding or editing one (the address being
 * edited, or none for a new one).
 */
export function useAddressBook(isActive: boolean) {
  const [addresses, setAddresses] = useState<Address[]>([]);
  const [loading, setLoading] = useState(false);
  const [deletingId, setDeletingId] = useState<number | null>(null);
  const [isEditorOpen, setIsEditorOpen] = useState(false);
  const [editing, setEditing] = useState<Address | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const res = await addressService.getAddresses();
      if (res.success && res.data) {
        setAddresses(res.data);
      }
    } catch {
      toast.error('Failed to load saved addresses');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (isActive) load();
  }, [isActive, load]);

  const startAdding = () => {
    setEditing(null);
    setIsEditorOpen(true);
  };

  const startEditing = (address: Address) => {
    setEditing(address);
    setIsEditorOpen(true);
  };

  const closeEditor = () => {
    setIsEditorOpen(false);
    setEditing(null);
  };

  /** Saves the form: true when it was saved, false when the store refused it, nothing when it said no without an error. */
  const save = async (payload: AddressPayload): Promise<boolean | void> => {
    try {
      if (editing) {
        const res = await addressService.updateAddress(editing.id, payload);
        if (res.success) {
          toast.success('Address updated successfully');
          load();
          return true;
        }
      } else {
        const res = await addressService.createAddress(payload);
        if (res.success) {
          toast.success('Address added successfully');
          load();
          return true;
        }
      }
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, 'Failed to save address'));
      return false;
    }
  };

  const setDefault = async (id: number) => {
    try {
      const res = await addressService.setDefaultAddress(id);
      if (res.success) {
        toast.success('Default address updated');
        load();
      }
    } catch {
      toast.error('Failed to set default address');
    }
  };

  const remove = async (id: number) => {
    if (!window.confirm('Are you sure you want to delete this address?')) return;
    setDeletingId(id);
    try {
      const res = await addressService.deleteAddress(id);
      if (res.success) {
        toast.success('Address deleted');
        load();
      }
    } catch {
      toast.error('Failed to delete address');
    } finally {
      setDeletingId(null);
    }
  };

  return { addresses, loading, deletingId, isEditorOpen, editing, startAdding, startEditing, closeEditor, save, setDefault, remove };
}
