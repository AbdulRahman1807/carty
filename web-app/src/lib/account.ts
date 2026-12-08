import type { User as UserRecord } from '../api/users';
import type { User } from '../types';

// The customer's account page: which tab is open, and the one form on it.

export const ACCOUNT_TABS = ['profile', 'orders', 'wishlist', 'addresses'] as const;
export type AccountTab = (typeof ACCOUNT_TABS)[number];

/** The account tab named in the address (?tab=orders), or the profile. */
export const tabFromSearchParams = (searchParams: URLSearchParams): AccountTab => {
  const tab = searchParams.get('tab');
  return ACCOUNT_TABS.find((known) => known === tab) ?? 'profile';
};

/** The profile form's complaint about a name, or undefined when it can be saved. Only the name can be changed. */
export const profileNameError = (name: string): string | undefined => (name.trim() ? undefined : 'Name is required');

/** The signed-in user once the store has saved their name: what the store answered, else what they already had. */
export const userAfterSave = (user: User, saved: Pick<UserRecord, 'name' | 'email_address' | 'phone_number' | 'role' | 'created_at'>, typedName: string): User => ({
  ...user,
  name: saved.name || typedName,
  email: saved.email_address || user.email,
  phone: saved.phone_number || user.phone,
  role: saved.role || user.role,
  createdAt: saved.created_at || user.createdAt,
});
