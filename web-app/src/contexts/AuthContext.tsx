import { createContext, useContext, useState, useEffect, ReactNode } from 'react';
import { useRevalidator } from 'react-router';
import type { User, AuthResponse } from '../types';
import authService, { LogoutResult } from '../api/authService';
import { TokenManager } from '../services/TokenManager';
import PaymentAPI from '../api/payment';
import { toast } from 'react-toastify/unstyled';
import { isOwner, isStoreTeam } from '../utils/roles';

interface AuthContextType {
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
    updateUser: (user: User) => void;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: ReactNode }) {
    const [user, setUser] = useState<User | null>(null);
    const [isLoading, setIsLoading] = useState(true);
    // The store settings loaded with the page depend on who is signed in (the team sees a draft
    // store, the public sees "coming soon"), so they are reloaded when that changes.
    const { revalidate } = useRevalidator();

    // Restore session ONCE on mount
    useEffect(() => {
        const loadUser = async () => {
            try {
                const result = await authService.getCurrentUser();
                if (result?.user) {
                    setUser(result.user);
                } else {
                    setUser(null);
                }
            } finally {
                setIsLoading(false);
            }
        };

        loadUser();
    }, []);

    // Listen for force logout events (e.g. 401 from API)
    useEffect(() => {
        const handleAuthLogout = () => {
            setUser(null);
            revalidate();
        };
        window.addEventListener('auth-logout', handleAuthLogout);
        return () => {
            window.removeEventListener('auth-logout', handleAuthLogout);
        };
    }, [revalidate]);

    const login = async (identifier: string, password: string) => {
        setIsLoading(true);
        try {
            const response = await authService.loginUser(identifier, password);
            if (response.success && response.user) {
                setUser(response.user);
                revalidate();
            }
            return response;
        } finally {
            setIsLoading(false);
        }
    };

    const register = async (userData: { name: string; email: string; password: string; phone?: string }) => {
        setIsLoading(true);
        try {
            const response = await authService.registerUser(userData);
            if (response.success && response.user) {
                setUser(response.user);
            }
            return response;
        } finally {
            setIsLoading(false);
        }
    };

    const logout = (): Promise<LogoutResult> => {
        // 1. Immediately clear local authentication state (0ms)
        setUser(null);
        TokenManager.clearTokenSync();
        PaymentAPI.clearAllRefundIntents();
        if (typeof window !== 'undefined') {
            try {
                localStorage.removeItem('shophub_current_user');
            } catch {
                // Ignore storage restrictions
            }
        }

        // 2. Initiate backend logout request asynchronously without blocking UI navigation
        const logoutPromise = authService.logoutUser();

        // 3. Handle backend session invalidation failure explicitly; once the session is gone,
        //    reload the store settings as the public sees them.
        logoutPromise.then((result) => {
            revalidate();
            if (!result.success) {
                console.error('[AuthContext] Backend logout session invalidation failed:', result.error);
                toast.error(result.error || 'Failed to invalidate server session');
            }
        });

        return logoutPromise;
    };

    const updateUser = (updatedUser: User) => {
        setUser(updatedUser);
    };

    return (
        <AuthContext.Provider
    value={{
        user,
        isAuthenticated: !!user,   // 🔥 FIX
        isStoreTeam: isStoreTeam(user),
        isOwner: isOwner(user),
        isLoading,
        login,
        register,
        logout,
        updateUser,
    }}
> 
            {children}
        </AuthContext.Provider>
    );
}

export function useAuth() {
    const context = useContext(AuthContext);
    if (!context) {
        throw new Error('useAuth must be used within an AuthProvider');
    }
    return context;
}
