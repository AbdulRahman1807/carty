import axios from 'axios';

/**
 * The message to show for a failed API call, whatever shape the failure has:
 * - apiService rejects with `{ message }`, already taken from the server's response;
 * - a raw axios error carries the server's `error` (a sentence) or `errors` (a list) in
 *   `response.data`; axios's own message ("Request failed with status code 422") is never shown;
 * - anything else that has a `message` (an Error) shows it.
 */
export const apiErrorMessage = (error: unknown, fallback: string): string => {
    if (axios.isAxiosError<{ error?: unknown; errors?: unknown }>(error)) {
        const data = error.response?.data;
        if (typeof data?.error === 'string' && data.error) return data.error;
        if (Array.isArray(data?.errors) && data.errors.length) return data.errors.join(', ');
        return fallback;
    }
    const message = (error as { message?: unknown } | null)?.message;
    if (typeof message === 'string' && message) return message;
    return fallback;
};
