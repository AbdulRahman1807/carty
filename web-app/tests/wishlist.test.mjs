import { describe, it, before, beforeEach } from 'node:test';
import assert from 'node:assert';
import { JSDOM } from 'jsdom';

const dom = new JSDOM('<!DOCTYPE html><html><body></body></html>', { url: 'http://127.0.0.1:5173/' });
globalThis.window = dom.window;
globalThis.document = dom.window.document;
globalThis.localStorage = dom.window.localStorage;
globalThis.sessionStorage = dom.window.sessionStorage;
globalThis.CustomEvent = dom.window.CustomEvent;

// An axios adapter that answers from the fake server's list and records every request.
const reply = (config, status, data = {}) => {
    const response = { data, status, statusText: String(status), headers: {}, config, request: {} };
    if (status < 400) return Promise.resolve(response);
    const error = new Error(`Request failed with status code ${status}`);
    error.isAxiosError = true;
    error.config = config;
    error.response = response;
    return Promise.reject(error);
};

describe('Wishlist kept on the server', () => {
    let apiClient;
    let wishlist;
    let calls;
    let serverList;
    let failWrites;
    let announced;

    before(async () => {
        ({ apiClient } = await import('../src/api/apiService.ts'));
        wishlist = await import('../src/utils/wishlist.ts');
        window.addEventListener('wishlist-updated', () => { announced += 1; });
    });

    beforeEach(() => {
        calls = [];
        announced = 0;
        failWrites = false;
        serverList = [{ id: 7 }, { id: 9 }];
        localStorage.clear();
        wishlist.clearWishlist();
        announced = 0;

        apiClient.defaults.adapter = async (config) => {
            calls.push(`${config.method} ${config.url}`);
            if (config.url === '/wishlist' && config.method === 'get') {
                return reply(config, 200, { success: true, data: serverList });
            }
            if (failWrites) return reply(config, 500, { success: false });
            return reply(config, 200, { success: true, data: {} });
        };
    });

    it('is filled from the server and says so', async () => {
        await wishlist.loadWishlist();

        assert.deepStrictEqual([...wishlist.getWishlist()].sort(), ['7', '9']);
        assert.strictEqual(wishlist.getWishlistCount(), 2);
        assert.strictEqual(announced, 1);
    });

    it('drops the browser-wide list kept before wishlists were per customer', async () => {
        localStorage.setItem('wishlist', JSON.stringify(['1', '2']));

        await wishlist.loadWishlist();

        assert.strictEqual(localStorage.getItem('wishlist'), null);
        assert.deepStrictEqual([...wishlist.getWishlist()].sort(), ['7', '9']);
    });

    it('is emptied when the customer leaves', async () => {
        await wishlist.loadWishlist();
        announced = 0;

        wishlist.clearWishlist();

        assert.strictEqual(wishlist.getWishlistCount(), 0);
        assert.strictEqual(announced, 1);
    });

    it('ignores a list that arrives after the customer has left', async () => {
        const loading = wishlist.loadWishlist();
        wishlist.clearWishlist();

        await loading;

        assert.strictEqual(wishlist.getWishlistCount(), 0);
    });

    it('does not restore a refused change after the customer has left', async () => {
        await wishlist.loadWishlist();
        failWrites = true;
        const removing = wishlist.toggleWishlistItem('7');
        wishlist.clearWishlist();

        await assert.rejects(removing);

        assert.strictEqual(wishlist.getWishlistCount(), 0);
    });

    it('saves a product on the server and shows it saved at once', async () => {
        const pending = wishlist.toggleWishlistItem('5');
        assert.ok(wishlist.getWishlist().has('5'), 'shown saved before the server has answered');

        assert.strictEqual(await pending, true);
        assert.deepStrictEqual(calls, ['put /wishlist/5']);
    });

    it('removes a saved product on the server', async () => {
        await wishlist.loadWishlist();
        calls = [];

        assert.strictEqual(await wishlist.toggleWishlistItem('7'), false);

        assert.ok(!wishlist.getWishlist().has('7'));
        assert.deepStrictEqual(calls, ['delete /wishlist/7']);
    });

    it('undoes the change and rejects when the server refuses', async () => {
        failWrites = true;

        await assert.rejects(wishlist.toggleWishlistItem('5'));

        assert.ok(!wishlist.getWishlist().has('5'));
        assert.strictEqual(announced, 2, 'announced the change and its undoing');
    });

    it('sends quick taps in the order they were made', async () => {
        await Promise.all([wishlist.toggleWishlistItem('5'), wishlist.toggleWishlistItem('5')]);

        assert.deepStrictEqual(calls, ['put /wishlist/5', 'delete /wishlist/5']);
        assert.ok(!wishlist.getWishlist().has('5'));
    });
});
