import { apiService, service } from './apiService';
import { TokenManager } from '../services/TokenManager';
import type { User, AuthResponse, UserRole } from '../types';
import { isStoreTeam } from '../utils/roles';
import { apiErrorMessage } from '../utils/apiError';

/** POST /login and /signup: a session token and the user it belongs to, or why not. */
interface SessionResponse {
    token?: string;
    role?: UserRole;
    user?: { role: UserRole };
    error?: string;
    errors?: string[];
}

/** GET /me: the signed-in user's account. */
interface AccountResponse {
    id: number;
    name?: string;
    email_address: string;
    phone_number?: string;
    role?: UserRole;
    email_verified?: boolean;
    email_verified_at?: string | null;
    created_at?: string;
    org_id?: number;
}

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
            const response = await service<SessionResponse>({
                url: '/login',
                method: 'post',
                data: { identifier, password },
            });

            if (response.success && response.data?.token) {
                await TokenManager.setToken(response.data.token, isStoreTeam(response.data?.user));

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
        } catch (error: unknown) {
            return {
                success: false,
                message: apiErrorMessage(error, 'Login failed'),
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
            // The store and the customer role come from the server, never from the form.
            const response = await service<SessionResponse>({
                url: '/signup',
                method: 'post',
                data: {
                    user: {
                        name: userData.name,
                        email_address: userData.email,
                        phone_number: userData.phone,
                        password: userData.password,
                        password_confirmation: userData.password,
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
        } catch (error: unknown) {
            return {
                success: false,
                message: apiErrorMessage(error, 'Registration failed'),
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
                    const errorMsg = response.message || 'Server session invalidation returned failure';
                    console.error('[authService] Backend logout failed:', errorMsg);
                    return { success: false, error: errorMsg };
                }
                return { success: true };
            } catch (error: unknown) {
                const errorMsg = apiErrorMessage(error, 'Network error during session invalidation');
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

            const response = await apiService.get<AccountResponse>('/me');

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

            if (isStoreTeam(user)) {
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

    sendPasswordResetEmail: async (email: string) => {
        return apiService.post('/passwords', { email });
    },

    /**
     * Changes the signed-in user's password. The server ends every other session and returns a
     * new token for this one, which replaces the old.
     */
    changePassword: async (
        user: Pick<User, 'role'>,
        currentPassword: string,
        password: string,
        passwordConfirmation: string
    ): Promise<void> => {
        const response = await apiService.patch<{ token?: string }>('/account/password', {
            current_password: currentPassword,
            password,
            password_confirmation: passwordConfirmation,
        });
        if (response.data?.token) {
            await TokenManager.setToken(response.data.token, isStoreTeam(user));
        }
    },

    resetPasswordWithToken: async (token: string, password: string) => {
        return apiService.put(`/passwords/${token}`, {
            token,
            password,
            password_confirmation: password
        });
    },

    verifyEmailToken: async (token: string): Promise<{ success: boolean; message?: string }> => {
        try {
            const response = await service<{ message?: string }>({
                url: '/email_verification/verify',
                method: 'post',
                data: { token },
            });
            if (response.success) {
                return { success: true, message: response.message || 'Email verified successfully' };
            }
            return {
                success: false,
                message: apiErrorMessage({ message: response.message ?? (response.error as { message?: string } | undefined)?.message }, 'Invalid or expired token'),
            };
        } catch (error: unknown) {
            return {
                success: false,
                message: apiErrorMessage(error, 'Verification failed'),
            };
        }
    },

    resendVerificationEmail: async (email?: string): Promise<{ success: boolean; message?: string }> => {
        try {
            const response = await service<{ message?: string }>({
                url: '/email_verification/resend',
                method: 'post',
                data: { email },
            });
            return {
                success: response.success,
                message: response.message || response.data?.message,
            };
        } catch (error: unknown) {
            return {
                success: false,
                message: apiErrorMessage(error, 'Failed to resend verification email'),
            };
        }
    },

};

export default authService;
