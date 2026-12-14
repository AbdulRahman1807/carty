import axios, {
    AxiosError,
    AxiosRequestConfig,
    AxiosResponse,
    InternalAxiosRequestConfig,
} from 'axios';
import { TokenManager } from '../services/TokenManager';
import { toast } from 'react-toastify/unstyled';

// --------------------
// API Response Types
// --------------------
export interface ApiResponse<T = unknown> {
    success: boolean;
    data?: T;
    error?: unknown;
    message?: string;
    status?: number;
    headers?: AxiosResponse['headers'];
}

/** What `service` rejects with when a request fails: the server's body and a message to show. */
export interface ApiError {
    success: false;
    error?: unknown;
    status?: number;
    message: string;
}

/** The JSON body the Rails API answers with ({ success, data, message } or { errors }). */
interface BackendBody {
    success?: boolean;
    data?: unknown;
    message?: string;
    error?: unknown;
    errors?: unknown;
}

// --------------------
// Utils
// --------------------
const formatError = (error: unknown): string => {
    if (!error) return '';
    if (typeof error === 'string') return error;
    if (Array.isArray(error)) return error.join(', ');
    if (typeof error === 'object') {
        const { message } = error as { message?: unknown };
        if (message && typeof message === 'string') return message;
        // If it's a Rails error object like { phone: ["is taken"], email: ["is taken"] }
        return Object.entries(error)
            .map(([field, msgs]) => `${field}: ${Array.isArray(msgs) ? msgs.join(', ') : msgs}`)
            .join(' | ');
    }
    return 'An error occurred';
};

// --------------------
// Axios Instance
// --------------------
export const API_BASE_URL = import.meta.env?.VITE_API_URL || '/api/v1';

export const apiClient = axios.create({
    baseURL: API_BASE_URL,
    timeout: 30000,
    withCredentials: true,
    headers: {
        Accept: 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
    },
});

// --------------------
// Request interceptor
// --------------------
apiClient.interceptors.request.use(
    async (config: InternalAxiosRequestConfig) => {
        // Always attach X-Requested-With for CSRF defense on cookie-based requests
        config.headers['X-Requested-With'] = 'XMLHttpRequest';

        const isAuthEndpoint =
            config.url?.includes('/login') ||
            config.url?.includes('/signup') ||
            config.url?.includes('/refresh');

        if (isAuthEndpoint) {
            // Prevent race conditions: wait for any in-flight logout to finish server cookie invalidation
            await TokenManager.waitForLogout();
        } else {
            const token = await TokenManager.getAccessToken();
            if (token) {
                config.headers.Authorization = `Bearer ${token}`;
            }
        }

        if (config.data instanceof FormData) {
            delete config.headers['Content-Type'];
        } else {
            config.headers['Content-Type'] = 'application/json';
        }

        return config;
    },
    (error: AxiosError) => {
        console.error('Request interceptor error:', error);
        return Promise.reject(error);
    }
);

// --------------------
// Session refresh
// --------------------
// An expired access token is renewed through POST /refresh (the backend keeps sessions for up to
// 90 days). /refresh sends no Authorization header: it is authenticated by the auth cookie, which
// always holds the latest token, so a tab holding an older token can't trip reuse detection.
const NO_REFRESH_URLS = ['/login', '/signup', '/refresh', '/logout'];

type RetryableRequest = InternalAxiosRequestConfig & { _retried?: boolean };

// The API's body: { success, message, data: { token, user } }.
interface RefreshResponse {
    data?: {
        token?: string;
    };
}

// 'ended': the server says the session is over. 'unreachable': it couldn't be asked (network, a
// server error), so the session may well still be good and is kept.
type RefreshOutcome = 'renewed' | 'ended' | 'unreachable';

// Parallel 401s share one refresh: each rotation retires the previous token.
let refreshPromise: Promise<RefreshOutcome> | null = null;

const refreshSession = (): Promise<RefreshOutcome> => {
    refreshPromise ??= (async () => {
        try {
            const response = await apiClient.post<RefreshResponse>('/refresh');
            const session = response.data?.data;
            if (!session?.token) return 'ended';
            await TokenManager.setToken(session.token);
            return 'renewed';
        } catch (error: unknown) {
            const status = axios.isAxiosError(error) ? error.response?.status : undefined;
            return status === 401 || status === 403 ? 'ended' : 'unreachable';
        } finally {
            refreshPromise = null;
        }
    })();
    return refreshPromise;
};

const endSession = async () => {
    await TokenManager.clearToken();
    if (typeof window !== 'undefined') {
        window.dispatchEvent(new CustomEvent('auth-logout', { detail: { reason: 'unauthorized' } }));
    }
};

// --------------------
// Response interceptor
// --------------------
apiClient.interceptors.response.use(
    (response: AxiosResponse) => {
        if (import.meta.env?.DEV) {
            console.info(`✅ ${response.config.method?.toUpperCase()} ${response.config.url}`, response.status);
        }
        return response;
    },
    async (error: AxiosError) => {
        if (import.meta.env?.DEV) {
            console.error(
                `❌ ${error.config?.method?.toUpperCase()} ${error.config?.url}`,
                error.response?.status,
                error.response?.data
            );
        }

        // Handle 401 Unauthorized: renew the session once and retry; sign out only if the server
        // says the session is over. A visitor with no session has nothing to end.
        const originalRequest = error.config as RetryableRequest | undefined;
        if (error.response?.status === 401 && originalRequest) {
            const url = originalRequest.url ?? '';
            const hasSession = typeof window !== 'undefined' && TokenManager.hasValidToken();
            if (hasSession && !NO_REFRESH_URLS.some((skipped) => url.includes(skipped))) {
                if (originalRequest._retried) {
                    await endSession();
                } else {
                    originalRequest._retried = true;
                    const outcome = await refreshSession();
                    if (outcome === 'renewed') return apiClient(originalRequest);
                    if (outcome === 'ended') await endSession();
                }
            }
        }

        return Promise.reject(error);
    }
);

// --------------------
// Generic Service
// --------------------
export type ApiRequestConfig = Omit<AxiosRequestConfig, 'url' | 'method'>;

export interface ServiceConfig extends ApiRequestConfig {
    url: string;
    method: 'get' | 'post' | 'put' | 'patch' | 'delete';
    data?: unknown;
    params?: unknown;
}

export async function service<T = unknown>(
    config: ServiceConfig
): Promise<ApiResponse<T>> {
    try {
        const response = await apiClient(config);
        const backend = response.data as BackendBody | undefined;

        return {
            success: backend?.success ?? true,
            data: (backend?.data ?? backend) as T,
            // Why, when a successful status says the request didn't succeed.
            ...(backend?.success === false
                ? { error: backend.error ?? backend.errors, message: formatError(backend.errors) || formatError(backend.error) || backend.message }
                : {}),
            status: response.status,
            headers: response.headers,
        };

    } catch (error: unknown) {
        if (axios.isAxiosError<BackendBody & { data?: { message?: string } }>(error)) {
            const backendError = error.response?.data;

            const message =
                formatError(backendError?.errors) ||
                formatError(backendError?.error) ||
                backendError?.message ||
                backendError?.data?.message ||
                error.response?.statusText ||
                error.message ||
                'Something went wrong';

            const rejection: ApiError = { success: false, error: backendError, status: error.response?.status, message };
            return Promise.reject(rejection);
        }

        toast.error('Network error');

        const rejection: ApiError = { success: false, status: 500, message: 'Network error' };
        return Promise.reject(rejection);
    }
}

export const apiService = {
    get: <T = unknown>(url: string, params?: unknown, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'get', ...(params !== undefined ? { params } : {}) }),
    post: <T = unknown>(url: string, data?: unknown, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'post', ...(data !== undefined ? { data } : {}) }),
    put: <T = unknown>(url: string, data?: unknown, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'put', ...(data !== undefined ? { data } : {}) }),
    patch: <T = unknown>(url: string, data?: unknown, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'patch', ...(data !== undefined ? { data } : {}) }),
    delete: <T = unknown>(url: string, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'delete' }),
};

export default service;
