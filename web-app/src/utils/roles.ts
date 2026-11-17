import type { User, UserRole } from '../types';

/**
 * The store team runs the admin panel. Owners can do everything; staff handle the catalogue,
 * collections, the online store's content, orders, shipping, cancellations, returns and reviews,
 * but not settings, the team, the activity log or refunds issued by hand. The API enforces the
 * same rules.
 */
export const STORE_TEAM_ROLES: readonly UserRole[] = ['owner', 'staff'];

export const ROLE_LABELS: Record<UserRole, string> = {
    owner: 'Owner',
    staff: 'Staff',
    customer: 'Customer',
};

export const isStoreTeam = (user: Pick<User, 'role'> | null | undefined): boolean =>
    !!user && STORE_TEAM_ROLES.includes(user.role);

export const isOwner = (user: Pick<User, 'role'> | null | undefined): boolean => user?.role === 'owner';
