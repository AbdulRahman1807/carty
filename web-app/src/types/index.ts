import type { Product } from './product';
export * from './product';

export interface CartItem extends Product {
  quantity: number;
}

export interface User {
  id: string;
  name: string;
  email: string;
  phone?: string;
  address?: string;
  role: 'admin' | 'manager' | 'user' | 'customer';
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
