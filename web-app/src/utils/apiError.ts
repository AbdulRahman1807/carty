/**
 * The message to show for a failed API call. apiService rejects with `{ message }` (already
 * taken from the server's `error`), axios errors carry `response.data.error`.
 */
export const apiErrorMessage = (error: unknown, fallback: string): string => {
    const err = error as { message?: unknown; response?: { data?: { error?: unknown } } } | null;
    const fromServer = err?.response?.data?.error;
    if (typeof fromServer === 'string' && fromServer) return fromServer;
    if (typeof err?.message === 'string' && err.message) return err.message;
    return fallback;
};
