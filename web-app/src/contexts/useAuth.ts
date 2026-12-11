import { createContext, useContext } from 'react';
import type { User, AuthResponse } from '../types';
import type { LogoutResult } from '../api/authService';

/** The signed-in user and the sign-in actions (AuthProvider). */
export interface AuthContextType {
    user: User | null;
    isAuthenticated: boolean;
    isLoading: boolean;
    /** Owner or staff: may use the admin panel. */
    isStoreTeam: boolean;
    /** May use settings, the team, the activity log and refunds issued by hand. */
    isOwner: boolean;
    login: (identifier: string, password: string) => Promise<AuthResponse>;
    register: (userData: { name: string; email: string; password: string; phone?: string }) => Promise<AuthResponse>;
    logout: () => Promise<LogoutResult>;
    /** Deletes the account (password confirmed) and signs out here; the server has ended every session. */
    deleteAccount: (password: string) => Promise<void>;
    updateUser: (user: User) => void;
}

export const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function useAuth() {
    const context = useContext(AuthContext);
    if (!context) {
        throw new Error('useAuth must be used within an AuthProvider');
    }
    return context;
}
