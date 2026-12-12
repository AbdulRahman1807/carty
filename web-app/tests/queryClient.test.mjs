// How the app's server-data loads behave when they fail: one more try after a network or server
// failure but never after a refusal, and one toast per failed load with the right message.
import { beforeEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import axios from 'axios';

const { toast } = await import('react-toastify/unstyled');
const { createQueryClient } = await import('../src/lib/queryClient.ts');

const toasts = [];
toast.error = (message) => toasts.push(message);

// Loads once with a query that always fails the given way; resolves to how often it was asked.
async function attemptsFor(error, options = {}) {
    let attempts = 0;
    const client = createQueryClient();
    await client
        .fetchQuery({
            queryKey: ['failing'],
            queryFn: () => {
                attempts += 1;
                return Promise.reject(error);
            },
            retryDelay: 0,
            ...options,
        })
        .catch(() => {});
    return attempts;
}

const axiosFailure = (status, data = {}) =>
    new axios.AxiosError('Request failed', 'ERR_BAD_RESPONSE', undefined, undefined, { status, data, statusText: '', headers: {}, config: {} });

describe('the query client', () => {
    beforeEach(() => {
        toasts.length = 0;
    });

    it('tries once more after a server or network failure', async () => {
        assert.equal(await attemptsFor({ success: false, status: 500, message: 'down' }), 2);
        assert.equal(await attemptsFor(new Error('Network Error')), 2);
        assert.equal(await attemptsFor(axiosFailure(503)), 2);
    });

    it('does not ask again after a refusal', async () => {
        assert.equal(await attemptsFor({ success: false, status: 404, message: 'Not found' }), 1);
        assert.equal(await attemptsFor(axiosFailure(403)), 1);
    });

    it('toasts once per failed load, with the server message when it has one', async () => {
        await attemptsFor({ success: false, status: 500, message: 'Store is busy' }, { meta: { errorMessage: 'Failed to load orders' } });
        assert.deepEqual(toasts, ['Store is busy']);
    });

    it('toasts the fixed message where the page always said the same thing', async () => {
        await attemptsFor({ success: false, status: 500, message: 'Store is busy' }, { meta: { errorMessage: 'Failed to load orders', alwaysErrorMessage: true } });
        assert.deepEqual(toasts, ['Failed to load orders']);
    });

    it('stays quiet for a load that names no message', async () => {
        await attemptsFor({ success: false, status: 500, message: 'down' });
        assert.deepEqual(toasts, []);
    });
});
