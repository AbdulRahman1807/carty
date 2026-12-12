import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import UserAPI from '../api/users';
import { profileNameError, userAfterSave } from '../lib/account';
import type { User } from '../types';
import { apiErrorMessage } from '../utils/apiError';

/**
 * Editing the signed-in customer's name on the account page. Only the name can be changed; the
 * form follows `user`, and `updateUser` is told the saved account.
 */
export function useProfileEdit(user: User | null, updateUser: (user: User) => void) {
  const [isEditing, setIsEditing] = useState(false);
  const [isSaving, setIsSaving] = useState(false);
  // What the customer typed; until then (and after a save or cancel) the saved name.
  const [typedName, setName] = useState<string | null>(null);
  const name = typedName ?? user?.name ?? '';
  const [error, setError] = useState<string | undefined>();

  const startEditing = () => setIsEditing(true);

  const changeName = (value: string) => {
    setName(value);
    setError(undefined);
  };

  const cancel = () => {
    if (!user) return;
    setName(null);
    setError(undefined);
    setIsEditing(false);
  };

  const save = async () => {
    if (!user) return;
    const nameError = profileNameError(name);
    setError(nameError);
    if (nameError) return;

    setIsSaving(true);
    try {
      const response = await UserAPI.update(Number(user.id), { name: name.trim() });

      if (!response.success || !response.data) {
        toast.error(response.message || 'Failed to update profile');
        return;
      }

      updateUser(userAfterSave(user, response.data, name.trim()));
      setName(null);
      setIsEditing(false);
      setError(undefined);
      toast.success('Profile updated successfully');
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, 'Failed to update profile'));
    } finally {
      setIsSaving(false);
    }
  };

  return { isEditing, isSaving, name, error, startEditing, changeName, cancel, save };
}
