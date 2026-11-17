import axios, {
    AxiosError,
    AxiosRequestConfig,
    AxiosResponse,
    InternalAxiosRequestConfig,
} from 'axios';
import { TokenManager } from '../services/TokenManager';
import { getPreviewStoreSlugFromLocation } from '../utils/storeResolution';
import { toast } from 'react-toastify/unstyled';

// --------------------
// API Response Types
// --------------------
export interface ApiResponse<T = any> {
    success: boolean;
    data?: T;
    error?: any;
    message?: string;
    status?: number;
    headers?: any;
}

// --------------------
// Utils
// --------------------
const formatError = (error: any): string => {
    if (!error) return '';
    if (typeof error === 'string') return error;
    if (Array.isArray(error)) return error.join(', ');
    if (typeof error === 'object') {
        if (error.message && typeof error.message === 'string') return error.message;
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
export const API_BASE_URL = import.meta?.env?.VITE_API_URL || '/api/v1';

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
        const previewSlug = getPreviewStoreSlugFromLocation();
        if (previewSlug) {
            config.headers['X-Preview-Store-Slug'] = previewSlug;
            config.headers['X-Preview-Tenant-Slug'] = previewSlug;
        }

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
// Response interceptor
// --------------------
apiClient.interceptors.response.use(
    (response: AxiosResponse) => {
        if (import.meta?.env?.DEV) {
            console.info(`✅ ${response.config.method?.toUpperCase()} ${response.config.url}`, response.status);
        }
        return response;
    },
    async (error: AxiosError) => {
        if (import.meta?.env?.DEV) {
            console.error(
                `❌ ${error.config?.method?.toUpperCase()} ${error.config?.url}`,
                error.response?.status,
                error.response?.data
            );
        }

        // Handle 401 Unauthorized
        if (error.response?.status === 401) {
            const originalRequest = error.config;
            if (!originalRequest?.url?.includes('/login') && !originalRequest?.url?.includes('/signup')) {
                await TokenManager.clearToken();
                // Redirect to login or dispatch an event if needed
                if (typeof window !== 'undefined') {
                    window.dispatchEvent(new CustomEvent('auth-logout', { detail: { reason: 'unauthorized' } }));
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
    data?: any;
    params?: any;
}

export async function service<T = any>(
    config: ServiceConfig
): Promise<ApiResponse<T>> {
    try {
        const response = await apiClient(config);
        const backend = response.data;

        return {
            success: backend?.success ?? true,
            data: backend?.data ?? backend,
            status: response.status,
            headers: response.headers,
        };

    } catch (error: any) {
        if (axios.isAxiosError(error)) {
            const backendError = error.response?.data;

            const message =
                formatError(backendError?.errors) ||
                formatError(backendError?.error) ||
                backendError?.message ||
                backendError?.data?.message ||
                error.response?.statusText ||
                error.message ||
                'Something went wrong';

            return Promise.reject({
                success: false,
                error: backendError,
                status: error.response?.status,
                message,
            });
        }

        toast.error('Network error');

        return Promise.reject({
            success: false,
            status: 500,
            message: 'Network error'
        });
    }
}

export const apiService = {
    get: <T = any>(url: string, params?: any, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'get', ...(params !== undefined ? { params } : {}) }),
    post: <T = any>(url: string, data?: any, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'post', ...(data !== undefined ? { data } : {}) }),
    put: <T = any>(url: string, data?: any, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'put', ...(data !== undefined ? { data } : {}) }),
    patch: <T = any>(url: string, data?: any, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'patch', ...(data !== undefined ? { data } : {}) }),
    delete: <T = any>(url: string, config?: ApiRequestConfig) =>
        service<T>({ ...config, url, method: 'delete' }),
};

export default service;
