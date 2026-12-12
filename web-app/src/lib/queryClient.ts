import axios from 'axios';
import { QueryCache, QueryClient } from '@tanstack/react-query';
import { toast } from 'react-toastify/unstyled';
import { apiErrorMessage } from '../utils/apiError';

declare module '@tanstack/react-query' {
    interface Register {
        // What to tell the person when the query fails: the server's message when it has one,
        // unless `alwaysErrorMessage` (pages whose load failures always said the same thing).
        queryMeta: { errorMessage?: string; alwaysErrorMessage?: boolean };
    }
}

// The HTTP status a failed request answered with: apiService rejects with { status }, raw axios
// calls with the response.
const failedStatus = (error: unknown): number | undefined =>
    axios.isAxiosError(error) ? error.response?.status : (error as { status?: number } | null)?.status;

export const createQueryClient = () =>
    new QueryClient({
        // Once per failed load, after its retry: toasting in the query itself would say it twice.
        queryCache: new QueryCache({
            onError: (error, query) => {
                const message = query.meta?.errorMessage;
                if (message) toast.error(query.meta?.alwaysErrorMessage ? message : apiErrorMessage(error, message));
            },
        }),
        defaultOptions: {
            queries: {
                // Once more after a network or server failure; asking again can't fix a refusal (4xx).
                retry: (failures, error) => {
                    const status = failedStatus(error);
                    return failures < 1 && !(status !== undefined && status >= 400 && status < 500);
                },
                refetchOnWindowFocus: false,
            },
        },
    });
