/**
 * TokenManager
 * Secure in-memory token manager and session lifecycle coordinator.
 * 
 * SECURITY ARCHITECTURE:
 * - Session credentials (JWTs) are isolated in module closure memory (`inMemoryToken`).
 * - Web browsers authenticate predominantly via HttpOnly, Secure, SameSite=Lax cookies
 *   ('carty_auth_token'), which cannot be extracted by JavaScript (XSS mitigation).
 * - No sensitive authentication tokens are written to `localStorage`.
 * - A non-sensitive boolean presence hint ('carty_logged_in') in localStorage tracks
 *   session state across tabs and browser restarts without exposing cryptographic secrets
 *   to DOM scrapers. It only decides whether a page load asks the server (/me); the cookie
 *   decides who is signed in and for how long (the store team's ends with the browser
 *   session, and a hint left behind costs one /me that answers 401).
 */

const LOGGED_IN_HINT_KEY = 'carty_logged_in';
const LEGACY_STORAGE_KEY = 'shophub_auth_token';
// Where an earlier version kept the store team's hint (one tab only); erased when seen.
const LEGACY_ADMIN_HINT_KEY = 'carty_admin_active';

let inMemoryToken: string | null = null;
// The logout in progress (authService.logoutUser); its result doesn't matter here, only that it ends.
let inFlightLogoutPromise: Promise<unknown> | null = null;

export const TokenManager = {
    /**
     * Retrieves the current access token from memory if present.
     * When null (e.g. after hard page reload or new tab), requests rely on the HttpOnly cookie.
     */
    getAccessToken: async (): Promise<string | null> => {
        return inMemoryToken;
    },

    /**
     * Sets the active authentication token in memory and records the session hint, shared by
     * every tab. Purges any legacy tokens from localStorage to prevent credential leakage.
     */
    setToken: async (token: string): Promise<void> => {
        inMemoryToken = token;
        if (typeof window !== 'undefined') {
            try {
                localStorage.setItem(LOGGED_IN_HINT_KEY, 'true');
                sessionStorage.removeItem(LEGACY_ADMIN_HINT_KEY);
                localStorage.removeItem(LEGACY_STORAGE_KEY);
            } catch {
                // Storage quota or disabled in private browsing
            }
        }
    },

    /**
     * Synchronously clears session credentials from memory and local storage markers.
     */
    clearTokenSync: (): void => {
        inMemoryToken = null;
        if (typeof window !== 'undefined') {
            try {
                localStorage.removeItem(LOGGED_IN_HINT_KEY);
                localStorage.removeItem(LEGACY_STORAGE_KEY);
                localStorage.removeItem('shophub_current_user');
                sessionStorage.removeItem('carty_session_active');
                sessionStorage.removeItem(LEGACY_ADMIN_HINT_KEY);
                sessionStorage.removeItem('shophub_current_user');
            } catch {
                // Silently ignore
            }
        }
    },

    /**
     * Clears session credentials from memory and local storage markers.
     */
    clearToken: async (): Promise<void> => {
        TokenManager.clearTokenSync();
    },

    /**
     * Records an active in-flight logout promise to synchronize state across asynchronous calls.
     */
    setLogoutPromise: (promise: Promise<unknown> | null): void => {
        inFlightLogoutPromise = promise;
    },

    /**
     * Retrieves the active in-flight logout promise, if one exists.
     */
    getLogoutPromise: (): Promise<unknown> | null => {
        return inFlightLogoutPromise;
    },

    /**
     * Waits for any in-flight logout to finish server cookie invalidation.
     */
    waitForLogout: async (): Promise<void> => {
        if (inFlightLogoutPromise) {
            try {
                await inFlightLogoutPromise;
            } catch {
                // Ignore errors during wait
            }
        }
    },

    /**
     * Checks if a session may be active (either via in-memory token or persistent login hint).
     */
    hasValidToken: (): boolean => {
        if (inMemoryToken) return true;
        if (typeof window !== 'undefined') {
            try {
                return localStorage.getItem(LOGGED_IN_HINT_KEY) === 'true';
            } catch {
                return false;
            }
        }
        return false;
    },

    /**
     * Diagnostic helper for verification and testing.
     */
    debugTokenStorage: async (): Promise<void> => {
        if (typeof window !== 'undefined') {
            const leakedToken = localStorage.getItem(LEGACY_STORAGE_KEY);
            if (leakedToken) {
                console.warn('SECURITY ALERT: Legacy auth token found in localStorage. Purging...');
                localStorage.removeItem(LEGACY_STORAGE_KEY);
            }
        }
    },
};
