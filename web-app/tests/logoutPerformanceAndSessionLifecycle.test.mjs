import { describe, it, before, beforeEach } from 'node:test';
import assert from 'node:assert';
import { JSDOM } from 'jsdom';

// Setup DOM environment before importing frontend modules
const dom = new JSDOM('<!DOCTYPE html><html><body></body></html>', {
    url: 'http://127.0.0.1:5173/',
});
globalThis.window = dom.window;
globalThis.document = dom.window.document;
globalThis.localStorage = dom.window.localStorage;
globalThis.sessionStorage = dom.window.sessionStorage;
globalThis.CustomEvent = dom.window.CustomEvent;

describe('Logout Performance, In-Flight Deduplication & Session Lifecycle', () => {
    let TokenManager;
    let authService;
    let apiService;

    before(async () => {
        const tokenManagerModule = await import('../src/services/TokenManager.ts');
        TokenManager = tokenManagerModule.TokenManager;

        const authServiceModule = await import('../src/api/authService.ts');
        authService = authServiceModule.authService;

        const apiServiceModule = await import('../src/api/apiService.ts');
        apiService = apiServiceModule.apiService;
    });

    beforeEach(() => {
        globalThis.localStorage.clear();
        globalThis.sessionStorage.clear();
        TokenManager.clearTokenSync();
    });

    it('immediately clears local auth state synchronously (0ms delay) upon logout initiation', async () => {
        // Setup authenticated state
        await TokenManager.setToken('test-jwt-token');
        globalThis.localStorage.setItem('shophub_current_user', JSON.stringify({ id: 1, name: 'Admin', role: 'admin' }));

        assert.strictEqual(TokenManager.hasValidToken(), true);
        assert.strictEqual(authService.isAuthenticated(), true);

        // Mock apiService.delete to verify local state clears BEFORE the request resolves
        let deleteCalled = false;
        let localStateClearedDuringRequest = false;

        const origDelete = apiService.delete;
        apiService.delete = async (url) => {
            deleteCalled = true;
            // Inspect local state while request is in-flight
            if (!TokenManager.hasValidToken() && !globalThis.localStorage.getItem('shophub_current_user')) {
                localStateClearedDuringRequest = true;
            }
            return { success: true, data: { message: 'Logged out' } };
        };

        try {
            const logoutPromise = authService.logoutUser();

            // Local state should ALREADY be wiped immediately
            assert.strictEqual(TokenManager.hasValidToken(), false, 'Token presence hint must be wiped immediately');
            assert.strictEqual(globalThis.localStorage.getItem('shophub_current_user'), null, 'User profile must be wiped immediately');
            assert.strictEqual(authService.isAuthenticated(), false, 'isAuthenticated() must immediately return false');

            const result = await logoutPromise;
            assert.strictEqual(deleteCalled, true);
            assert.strictEqual(localStateClearedDuringRequest, true, 'Local auth state must be cleared while backend request runs');
            assert.strictEqual(result.success, true);
        } finally {
            apiService.delete = origDelete;
        }
    });

    it('deduplicates repeated concurrent logout calls to prevent multiple DELETE requests', async () => {
        let deleteCallCount = 0;
        let resolveDelete;
        const deletePromise = new Promise((resolve) => {
            resolveDelete = resolve;
        });

        const origDelete = apiService.delete;
        apiService.delete = async () => {
            deleteCallCount++;
            await deletePromise;
            return { success: true };
        };

        try {
            // Trigger 5 rapid logout calls (simulating repeated button clicks)
            const p1 = authService.logoutUser();
            const p2 = authService.logoutUser();
            const p3 = authService.logoutUser();
            const p4 = authService.logoutUser();
            const p5 = authService.logoutUser();

            // Verify they return the same in-flight promise
            assert.strictEqual(p1, p2, 'Repeated clicks must return the same in-flight promise');
            assert.strictEqual(p1, p3);
            assert.strictEqual(p1, p4);
            assert.strictEqual(p1, p5);

            // Exactly 1 network request was dispatched
            assert.strictEqual(deleteCallCount, 1, 'Only one backend DELETE request should be dispatched');

            resolveDelete();
            const [r1, r2, r3, r4, r5] = await Promise.all([p1, p2, p3, p4, p5]);

            assert.strictEqual(r1.success, true);
            assert.strictEqual(r2.success, true);
            assert.strictEqual(r3.success, true);
            assert.strictEqual(r4.success, true);
            assert.strictEqual(r5.success, true);
            assert.strictEqual(deleteCallCount, 1);
        } finally {
            resolveDelete?.();
            apiService.delete = origDelete;
        }
    });

    it('handles backend logout failures explicitly and reports failure without throwing uncaught errors', async () => {
        const origDelete = apiService.delete;
        apiService.delete = async () => {
            throw new Error('Network offline or backend timeout');
        };

        try {
            const result = await authService.logoutUser();
            assert.strictEqual(result.success, false, 'Result must indicate failure when network error occurs');
            assert.ok(result.error?.includes('Network offline') || result.error?.includes('Network error'), 'Result must include error message');

            // Even when backend fails, local auth state must still be wiped for safety
            assert.strictEqual(TokenManager.hasValidToken(), false);
            assert.strictEqual(globalThis.localStorage.getItem('shophub_current_user'), null);
        } finally {
            apiService.delete = origDelete;
        }
    });

    it('strictly preserves guest-cart items and pending-migration records across logout', async () => {
        // Setup guest cart and pending migration data in localStorage
        const sampleGuestCart = {
            items: [{ id: 'prod-1', product_id: 1, variant_id: 10, quantity: 2, price: 500, attempted_quantity: 0 }],
            total: 1000,
            item_count: 2,
        };
        const samplePendingMigration = {
            migration_id: 'mig-uuid-12345',
            items: [{ product_id: 1, variant_id: 10, quantity: 2 }],
            status: 'pending',
            tenant_slug: 'carty',
        };

        globalThis.localStorage.setItem('carty_guest_cart_carty', JSON.stringify(sampleGuestCart));
        globalThis.localStorage.setItem('carty_pending_migration_carty', JSON.stringify(samplePendingMigration));
        globalThis.localStorage.setItem('carty_tenant_slug', 'carty');

        // Authenticated user state
        await TokenManager.setToken('session-token');
        globalThis.localStorage.setItem('shophub_current_user', JSON.stringify({ id: 2, name: 'Customer' }));

        const origDelete = apiService.delete;
        apiService.delete = async () => ({ success: true });

        try {
            await authService.logoutUser();

            // Verify guest-cart and migration records are completely intact
            const preservedCart = JSON.parse(globalThis.localStorage.getItem('carty_guest_cart_carty'));
            const preservedMigration = JSON.parse(globalThis.localStorage.getItem('carty_pending_migration_carty'));
            const preservedTenant = globalThis.localStorage.getItem('carty_tenant_slug');

            assert.deepStrictEqual(preservedCart, sampleGuestCart, 'Guest cart in localStorage must survive logout');
            assert.deepStrictEqual(preservedMigration, samplePendingMigration, 'Pending migration record in localStorage must survive logout');
            assert.strictEqual(preservedTenant, 'carty', 'Tenant slug in localStorage must survive logout');

            // Only user credentials were removed
            assert.strictEqual(globalThis.localStorage.getItem('shophub_current_user'), null);
            assert.strictEqual(globalThis.localStorage.getItem('carty_logged_in'), null);
        } finally {
            apiService.delete = origDelete;
        }
    });

    it('prevents race conditions by synchronizing in-flight logout before subsequent logins', async () => {
        let logoutResolved = false;
        let loginExecutedAfterLogout = false;

        let finishLogout;
        const logoutDelay = new Promise((resolve) => { finishLogout = resolve; });

        const origDelete = apiService.delete;
        const origService = apiService.post;

        apiService.delete = async () => {
            await logoutDelay;
            logoutResolved = true;
            return { success: true };
        };

        // Start logout
        const logoutPromise = authService.logoutUser();
        assert.strictEqual(authService.isLogoutPending(), true);

        // While logout is running, call waitForPendingLogout
        const waitPromise = authService.waitForPendingLogout().then(() => {
            if (logoutResolved) {
                loginExecutedAfterLogout = true;
            }
        });

        finishLogout();
        await Promise.all([logoutPromise, waitPromise]);

        assert.strictEqual(loginExecutedAfterLogout, true, 'Subsequent operations must wait for logout to resolve');
        assert.strictEqual(authService.isLogoutPending(), false);

        apiService.delete = origDelete;
    });
});
