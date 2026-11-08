import { apiService, service } from './apiService';
import { TokenManager } from '../services/TokenManager';
import type { User, AuthResponse } from '../types';

export interface LogoutResult {
    success: boolean;
    error?: string;
}

let inFlightLogoutPromise: Promise<LogoutResult> | null = null;

// Auth Service
export const authService = {
    loginUser: async (identifier: string, password: string): Promise<AuthResponse> => {
        // Prevent race condition: wait for any pending logout to complete session invalidation
        if (inFlightLogoutPromise) {
            await inFlightLogoutPromise;
        }
        try {
            const response = await service<any>({
                url: '/login',
                method: 'post',
                data: { identifier, password },
            });

            if (response.success && response.data?.token) {
                const isAdmin = response.data?.user?.role === 'admin';
                await TokenManager.setToken(response.data.token, isAdmin);

                // Fetch the user profile after login
                const userResult = await authService.getCurrentUser();
                if (!userResult?.user) {
                    await TokenManager.clearToken();
                    return {
                        success: false,
                        message: 'Login failed to load user profile',
                    };
                }

                return {
                    success: true,
                    message: 'Login successful',
                    token: response.data.token,
                    user: userResult.user
                };
            }

            return {
                success: false,
                message: response.data?.error || response.data?.errors?.join(', ') || 'Invalid credentials',
            };
        } catch (error: any) {
            return {
                success: false,
                message: error.message || 'Login failed',
            };
        }
    },

    registerUser: async (userData: {
        name: string;
        email: string;
        password: string;
        phone?: string;
    }): Promise<AuthResponse> => {
        // Prevent race condition: wait for any pending logout to complete session invalidation
        if (inFlightLogoutPromise) {
            await inFlightLogoutPromise;
        }
        try {
            const response = await service<any>({
                url: '/signup',
                method: 'post',
                data: {
                    user: {
                        name: userData.name,
                        email_address: userData.email,
                        phone_number: userData.phone,
                        password: userData.password,
                        password_confirmation: userData.password,
                        org_id: 1,
                        role: 'customer'
                    }
                },
            });

            if (response.success && response.data?.token) {
                await TokenManager.setToken(response.data.token);

                // Fetch the user profile after signup
                const userResult = await authService.getCurrentUser();
                if (!userResult?.user) {
                    await TokenManager.clearToken();
                    return {
                        success: false,
                        message: 'Registration failed to load user profile',
                    };
                }

                return {
                    success: true,
                    message: 'Registration successful',
                    token: response.data.token,
                    user: userResult.user,
                    role: response.data.role || 'customer'
                };
            }

            return {
                success: false,
                message: response.data?.errors?.join(', ') || response.data?.error || 'Registration failed',
            };
        } catch (error: any) {
            return {
                success: false,
                message: error.message || 'Registration failed',
            };
        }
    },

    logoutUser: (): Promise<LogoutResult> => {
        // 1. Immediately wipe client credentials & storage hints (0ms latency)
        TokenManager.clearTokenSync();
        if (typeof window !== 'undefined') {
            try {
                localStorage.removeItem('shophub_current_user');
            } catch {
                // Ignore storage restrictions
            }
        }

        // 2. Prevent duplicate logout requests from repeated clicks
        if (inFlightLogoutPromise) {
            return inFlightLogoutPromise;
        }

        // 3. Dispatch backend logout request without blocking caller UI transitions
        const logoutPromise = (async (): Promise<LogoutResult> => {
            try {
                const response = await apiService.delete('/logout');
                if (response.success === false) {
                    const errorMsg = response.message || response.error || 'Server session invalidation returned failure';
                    console.error('[authService] Backend logout failed:', errorMsg);
                    return { success: false, error: errorMsg };
                }
                return { success: true };
            } catch (error: any) {
                const errorMsg = error?.message || error?.error || 'Network error during session invalidation';
                console.error('[authService] Logout network request failed:', errorMsg);
                return { success: false, error: errorMsg };
            } finally {
                inFlightLogoutPromise = null;
                TokenManager.setLogoutPromise(null);
            }
        })();

        inFlightLogoutPromise = logoutPromise;
        TokenManager.setLogoutPromise(logoutPromise);

        return inFlightLogoutPromise;
    },

    isLogoutPending: (): boolean => inFlightLogoutPromise !== null,

    waitForPendingLogout: async (): Promise<void> => {
        if (inFlightLogoutPromise) {
            try {
                await inFlightLogoutPromise;
            } catch {
                // Ignore errors during wait
            }
        }
    },

    getCurrentUser: async (): Promise<{ success: boolean; user?: User } | null> => {
        try {
            if (inFlightLogoutPromise) {
                return null;
            }
            const hasToken = TokenManager.hasValidToken();
            if (!hasToken) return null;

            const response = await apiService.get('/me');

            if (!response.success || !response.data) {
                TokenManager.clearTokenSync();
                localStorage.removeItem('shophub_current_user');
                sessionStorage.removeItem('shophub_current_user');
                return null;
            }

            const userData = response.data;
            const user: User = {
                id: userData.id.toString(),
                name: userData.name || userData.email_address?.split('@')[0] || 'User',
                email: userData.email_address,
                phone: userData.phone_number,
                role: userData.role || 'customer',
                emailVerified: Boolean(userData.email_verified ?? userData.email_verified_at),
                createdAt: userData.created_at || new Date().toISOString(),
                orgId: userData.org_id,
            };

            if (user.role === 'admin') {
                sessionStorage.setItem('shophub_current_user', JSON.stringify(user));
                localStorage.removeItem('shophub_current_user');
            } else {
                localStorage.setItem('shophub_current_user', JSON.stringify(user));
                sessionStorage.removeItem('shophub_current_user');
            }

            return {
                success: true,
                user,
            };
        } catch (error) {
            console.error('Error fetching current user:', error);
            TokenManager.clearTokenSync();
            localStorage.removeItem('shophub_current_user');
            sessionStorage.removeItem('shophub_current_user');
            return null;
        }
    },

    isAuthenticated: (): boolean => {
        // The presence hint is solely a session restoration trigger, never proof of authentication.
        // Proof requires a verified active user profile in client state.
        if (typeof window !== 'undefined') {
            const cachedUser = localStorage.getItem('shophub_current_user') || sessionStorage.getItem('shophub_current_user');
            if (cachedUser && TokenManager.hasValidToken()) {
                try {
                    const parsed = JSON.parse(cachedUser);
                    return Boolean(parsed?.id);
                } catch {
                    return false;
                }
            }
        }
        return false;
    },

    sendPasswordResetEmail: async (email: string): Promise<any> => {
        return apiService.post('/passwords', { email });
    },

    resetPasswordWithToken: async (token: string, password: string): Promise<any> => {
        return apiService.put(`/passwords/${token}`, {
            token,
            password,
            password_confirmation: password
        });
    },

    verifyEmailToken: async (token: string, tenantSlug?: string): Promise<{ success: boolean; message?: string }> => {
        try {
            const headers = tenantSlug ? { 'X-Tenant-Slug': tenantSlug } : undefined;
            const response = await service<any>({
                url: '/email_verification/verify',
                method: 'post',
                data: { token },
                headers
            });
            if (response.success) {
                return { success: true, message: response.message || 'Email verified successfully' };
            }
            return {
                success: false,
                message: response.error?.message || response.error || response.message || 'Invalid or expired token',
            };
        } catch (error: any) {
            return {
                success: false,
                message: error.response?.data?.error || error.message || 'Verification failed',
            };
        }
    },

    resendVerificationEmail: async (email?: string, tenantSlug?: string): Promise<{ success: boolean; message?: string }> => {
        try {
            const headers = tenantSlug ? { 'X-Tenant-Slug': tenantSlug } : undefined;
            const response = await service<any>({
                url: '/email_verification/resend',
                method: 'post',
                data: { email },
                headers
            });
            return {
                success: response.success,
                message: response.message || (response.data as any)?.message,
            };
        } catch (error: any) {
            return {
                success: false,
                message: error.response?.data?.error || error.message || 'Failed to resend verification email',
            };
        }
    },

    isAdmin: (user: User | null): boolean => {
        return user?.role === 'admin';
    }
};

export default authService;
