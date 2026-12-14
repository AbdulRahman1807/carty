import { describe, it, before, beforeEach } from 'node:test';
import assert from 'node:assert';
import { JSDOM } from 'jsdom';

const dom = new JSDOM('<!DOCTYPE html><html><body></body></html>', { url: 'http://127.0.0.1:5173/' });
globalThis.window = dom.window;
globalThis.document = dom.window.document;
globalThis.localStorage = dom.window.localStorage;
globalThis.sessionStorage = dom.window.sessionStorage;
globalThis.CustomEvent = dom.window.CustomEvent;

// An axios adapter that answers from `handler(config)` and records every request.
const reply = (config, status, data = {}) => {
    const response = { data, status, statusText: String(status), headers: {}, config, request: {} };
    if (status < 400) return Promise.resolve(response);
    const error = new Error(`Request failed with status code ${status}`);
    error.isAxiosError = true;
    error.config = config;
    error.response = response;
    return Promise.reject(error);
};

describe('Session refresh on 401', () => {
    let apiClient;
    let TokenManager;
    let calls;
    let logouts;
    let refreshStatus;
    let refreshToken;
    let staleTokens;

    before(async () => {
        ({ apiClient } = await import('../src/api/apiService.ts'));
        ({ TokenManager } = await import('../src/services/TokenManager.ts'));
        window.addEventListener('auth-logout', () => { logouts += 1; });
    });

    beforeEach(async () => {
        calls = [];
        logouts = 0;
        refreshStatus = 200;
        refreshToken = 'fresh-token';
        staleTokens = new Set(['old-token']);
        localStorage.clear();
        sessionStorage.clear();
        TokenManager.clearTokenSync();
        await TokenManager.setToken('old-token');

        apiClient.defaults.adapter = async (config) => {
            calls.push({ url: config.url, authorization: config.headers.Authorization });
            if (config.url === '/refresh') {
                return refreshStatus === 200
                    ? reply(config, 200, { success: true, data: { token: refreshToken, user: { role: 'customer' } } })
                    : reply(config, refreshStatus, { success: false });
            }
            const bearer = String(config.headers.Authorization ?? '').replace('Bearer ', '');
            return staleTokens.has(bearer) ? reply(config, 401) : reply(config, 200, { url: config.url });
        };
    });

    const urlsCalled = (url) => calls.filter((call) => call.url === url).length;

    it('refreshes once, retries the request with the new token and stays signed in', async () => {
        const response = await apiClient.get('/orders');

        assert.strictEqual(response.status, 200);
        assert.strictEqual(urlsCalled('/refresh'), 1);
        assert.strictEqual(calls.filter((call) => call.url === '/orders').at(-1).authorization, 'Bearer fresh-token');
        assert.strictEqual(await TokenManager.getAccessToken(), 'fresh-token');
        assert.strictEqual(logouts, 0);
    });

    it('sends /refresh without an Authorization header (the cookie authenticates it)', async () => {
        await apiClient.get('/orders');
        assert.strictEqual(calls.find((call) => call.url === '/refresh').authorization, undefined);
    });

    it('shares one refresh between parallel 401s and retries every request', async () => {
        const responses = await Promise.all([apiClient.get('/a'), apiClient.get('/b'), apiClient.get('/c')]);

        assert.deepStrictEqual(responses.map((response) => response.status), [200, 200, 200]);
        assert.strictEqual(urlsCalled('/refresh'), 1);
        assert.strictEqual(logouts, 0);
    });

    it('signs out once when the refresh fails', async () => {
        refreshStatus = 401;

        await assert.rejects(apiClient.get('/orders'), (error) => error.response.status === 401);

        assert.strictEqual(urlsCalled('/refresh'), 1);
        assert.strictEqual(logouts, 1);
        assert.strictEqual(TokenManager.hasValidToken(), false);
    });

    it('does not loop when the retried request is still unauthorized', async () => {
        refreshToken = 'old-token'; // the refresh "succeeds" but the new token is still rejected

        await assert.rejects(apiClient.get('/orders'), (error) => error.response.status === 401);

        assert.strictEqual(urlsCalled('/refresh'), 1);
        assert.strictEqual(urlsCalled('/orders'), 2);
        assert.strictEqual(logouts, 1);
    });

    it('does not refresh for a guest', async () => {
        TokenManager.clearTokenSync();
        apiClient.defaults.adapter = async (config) => {
            calls.push({ url: config.url });
            return reply(config, 401);
        };

        await assert.rejects(apiClient.get('/me'));

        assert.strictEqual(urlsCalled('/refresh'), 0);
    });

    it('does not refresh when /login, /signup or /logout answer 401', async () => {
        apiClient.defaults.adapter = async (config) => {
            calls.push({ url: config.url });
            return reply(config, 401);
        };

        for (const url of ['/login', '/signup', '/logout']) {
            await assert.rejects(apiClient.post(url, {}));
        }

        assert.strictEqual(urlsCalled('/refresh'), 0);
        assert.strictEqual(logouts, 0);
    });

    it('keeps the session when the refresh cannot be reached', async () => {
        refreshStatus = 503;

        await assert.rejects(apiClient.get('/orders'), (error) => error.response.status === 401);

        assert.strictEqual(logouts, 0);
        assert.strictEqual(TokenManager.hasValidToken(), true);
    });

    it('has no session to end for a guest', async () => {
        TokenManager.clearTokenSync();
        apiClient.defaults.adapter = async (config) => reply(config, 401);

        await assert.rejects(apiClient.get('/orders/1'));

        assert.strictEqual(logouts, 0);
    });
});
