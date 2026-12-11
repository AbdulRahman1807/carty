// The "signed in" hint the app keeps beside the HttpOnly auth cookie (services/TokenManager): it
// only decides whether a page load asks the server who is signed in (/me). The cookie decides
// whether anyone is; the hint must not sign anyone out on its own.
import { describe, it, before, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { JSDOM } from 'jsdom';

const dom = new JSDOM('<!DOCTYPE html><html><body></body></html>', { url: 'http://127.0.0.1:5173/' });
globalThis.window = dom.window;
globalThis.document = dom.window.document;
globalThis.localStorage = dom.window.localStorage;
globalThis.sessionStorage = dom.window.sessionStorage;
globalThis.CustomEvent = dom.window.CustomEvent;

let TokenManager;
let authService;
let apiService;

before(async () => {
  ({ TokenManager } = await import('../src/services/TokenManager.ts'));
  ({ authService } = await import('../src/api/authService.ts'));
  ({ apiService } = await import('../src/api/apiService.ts'));
});

beforeEach(() => {
  localStorage.clear();
  sessionStorage.clear();
  TokenManager.clearTokenSync();
});

describe('a page load that cannot reach the server (F36)', () => {
  const originalGet = () => apiService.get;
  let restore;
  beforeEach(() => { const get = originalGet(); restore = () => { apiService.get = get; }; });
  afterEach(() => restore());

  for (const [name, failure] of [
    ['a network error', { success: false, status: 500, message: 'Network error' }],
    ['a server error', { success: false, status: 503, message: 'Service Unavailable' }],
  ]) {
    it(`keeps the hint after ${name}, so the next load asks again`, async () => {
      await TokenManager.setToken('jwt');
      apiService.get = async () => { throw failure; };

      assert.equal(await authService.getCurrentUser(), null);
      assert.equal(localStorage.getItem('carty_logged_in'), 'true');
    });
  }

  it('drops the hint when the server says nobody is signed in', async () => {
    await TokenManager.setToken('jwt');
    apiService.get = async () => { throw { success: false, status: 401, message: 'Unauthorized' }; };

    assert.equal(await authService.getCurrentUser(), null);
    assert.equal(localStorage.getItem('carty_logged_in'), null);
  });
});

describe("the store team's hint (F37)", () => {
  it('is shared by every tab, as their session cookie is', async () => {
    await TokenManager.setToken('jwt', true);
    // Another tab: same localStorage, its own (empty) sessionStorage, nothing in memory.
    sessionStorage.clear();
    const { TokenManager: otherTab } = await import('../src/services/TokenManager.ts?another-tab');

    assert.equal(otherTab.hasValidToken(), true);
  });

  it('is cleared on sign-out like everyone else\'s', async () => {
    await TokenManager.setToken('jwt', true);
    TokenManager.clearTokenSync();
    assert.equal(TokenManager.hasValidToken(), false);
  });
});
