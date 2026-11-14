import type { Product } from './product';
export * from './product';

export interface CartItem extends Product {
  quantity: number;
}

export type UserRole = 'owner' | 'staff' | 'customer';

export interface User {
  id: string;
  name: string;
  email: string;
  phone?: string;
  address?: string;
  role: UserRole;
  emailVerified: boolean;
  createdAt: string;
  orgId?: number;
}

export interface AuthResponse {
  success: boolean;
  message: string;
  user?: User;
  token?: string;
  role?: string;
}
