import { useState, useEffect, useCallback, ReactNode } from 'react';
import { AuthContext } from './useAuth';
import { useRevalidator } from 'react-router';
import { useQueryClient } from '@tanstack/react-query';
import type { User } from '../types';
import authService, { LogoutResult } from '../api/authService';
import { TokenManager } from '../services/TokenManager';
import { toast } from 'react-toastify/unstyled';
import { isOwner, isStoreTeam } from '../utils/roles';
import { clearWishlist, loadWishlist } from '../utils/wishlist';
import { clearRecentlyViewed } from '../utils/recentlyViewed';
import { STOREFRONT_CONFIG_KEY } from './useStorefront';

export function AuthProvider({ children }: { children: ReactNode }) {
    const [user, setUser] = useState<User | null>(null);
    const [isLoading, setIsLoading] = useState(true);
    // The store settings loaded with the page depend on who is signed in (the team sees a draft
    // store, the public sees "coming soon"), so they are reloaded when that changes.
    const { revalidate } = useRevalidator();
    const queryClient = useQueryClient();
    // Nothing loaded for this person may show to whoever signs in next in this tab (the public
    // store config is the same for everyone).
    const forgetLoadedData = useCallback(
        () => queryClient.removeQueries({ predicate: (query) => query.queryKey[0] !== STOREFRONT_CONFIG_KEY[0] }),
        [queryClient],
    );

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

    // The wishlist belongs to whoever is signed in: loaded when they are, dropped when they leave.
    const userId = user?.id;
    useEffect(() => {
        if (!userId) {
            clearWishlist();
            return;
        }
        // Hearts just show empty if it can't be read.
        loadWishlist().catch(() => undefined);
    }, [userId]);

    // Listen for force logout events (e.g. 401 from API)
    useEffect(() => {
        const handleAuthLogout = () => {
            setUser(null);
            forgetLoadedData();
            clearRecentlyViewed();
            revalidate();
        };
        window.addEventListener('auth-logout', handleAuthLogout);
        return () => {
            window.removeEventListener('auth-logout', handleAuthLogout);
        };
    }, [revalidate, forgetLoadedData]);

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

    // Forgets the signed-in customer in this browser.
    const clearLocalSession = () => {
        setUser(null);
        forgetLoadedData();
        TokenManager.clearTokenSync();
        clearRecentlyViewed();
        if (typeof window !== 'undefined') {
            try {
                localStorage.removeItem('shophub_current_user');
            } catch {
                // Ignore storage restrictions
            }
        }
    };

    const logout = (): Promise<LogoutResult> => {
        // 1. Immediately clear local authentication state (0ms)
        clearLocalSession();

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

    // No /logout afterwards: deleting the account already ended every session.
    const deleteAccount = async (password: string) => {
        await authService.deleteAccount(password);
        clearLocalSession();
        revalidate();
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
        deleteAccount,
        updateUser,
    }}
> 
            {children}
        </AuthContext.Provider>
    );
}
