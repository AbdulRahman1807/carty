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

/**
 * The messages to show for a failed API call, one per problem: when the server answers with a
 * list (`error` or `errors` as an array, e.g. every validation problem of a product), each item;
 * otherwise the single message from apiErrorMessage, never split (a sentence may contain commas).
 */
export const apiErrorMessages = (error: unknown, fallback: string): string[] => {
    // A raw axios error carries the server's body in response.data; apiService's rejection in `error`.
    const body: unknown = axios.isAxiosError(error)
        ? error.response?.data
        : (error as { error?: unknown } | null)?.error;
    if (body && typeof body === 'object') {
        for (const list of [(body as { errors?: unknown }).errors, (body as { error?: unknown }).error]) {
            if (!Array.isArray(list)) continue;
            const messages = list.filter((item): item is string => typeof item === 'string' && item !== '');
            if (messages.length) return messages;
        }
    }
    return [apiErrorMessage(error, fallback)];
};
