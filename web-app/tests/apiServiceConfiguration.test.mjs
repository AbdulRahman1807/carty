import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { apiService, apiClient } from '../src/api/apiService.ts';

describe('API Service Request Configuration & Method Precedence', () => {
  let capturedConfig = null;

  beforeEach(() => {
    capturedConfig = null;
    // Intercept outbound Axios requests using native adapter
    apiClient.defaults.adapter = async (config) => {
      capturedConfig = config;
      return {
        data: { success: true, data: { ok: true } },
        status: 200,
        statusText: 'OK',
        headers: {},
        config,
      };
    };
  });

  describe('DELETE Configuration Forwarding', () => {
    it('preserves custom headers in the underlying request', async () => {
      await apiService.delete('/items/42', {
        headers: {
          'X-Custom-Header': 'DeleteAuditToken-99',
          'X-Client-Trace-Id': 'trace-del-001',
        },
      });

      assert.ok(capturedConfig, 'Request should have been executed');
      assert.strictEqual(capturedConfig.headers['X-Custom-Header'], 'DeleteAuditToken-99');
      assert.strictEqual(capturedConfig.headers['X-Client-Trace-Id'], 'trace-del-001');
    });

    it('preserves query parameters supplied in configuration', async () => {
      await apiService.delete('/cart/item', {
        params: {
          item_id: 101,
          force_release: true,
          reason: 'user_cancelled',
        },
      });

      assert.ok(capturedConfig, 'Request should have been executed');
      assert.deepStrictEqual(capturedConfig.params, {
        item_id: 101,
        force_release: true,
        reason: 'user_cancelled',
      });
    });

    it('preserves timeout, abort signal, and other Axios request options', async () => {
      const controller = new AbortController();
      await apiService.delete('/account/session', {
        timeout: 4500,
        signal: controller.signal,
      });

      assert.ok(capturedConfig, 'Request should have been executed');
      assert.strictEqual(capturedConfig.timeout, 4500);
      assert.strictEqual(capturedConfig.signal, controller.signal);
    });

    it('ensures requested URL and HTTP method remain strictly correct', async () => {
      await apiService.delete('/categories/15');

      assert.ok(capturedConfig, 'Request should have been executed');
      assert.strictEqual(capturedConfig.url, '/categories/15');
      assert.strictEqual(capturedConfig.method, 'delete');
    });

    it('guarantees supplied configuration cannot override intended URL or HTTP method', async () => {
      // Malicious or accidental configuration attempting to override method/url
      await apiService.delete('/products/999', {
        url: '/bypassed/admin/wipe',
        method: 'get',
        headers: { 'X-Audit': 'verified' },
      });

      assert.ok(capturedConfig, 'Request should have been executed');
      assert.strictEqual(capturedConfig.url, '/products/999', 'Intended URL must not be overridden');
      assert.strictEqual(capturedConfig.method, 'delete', 'Intended DELETE method must not be overridden');
      assert.strictEqual(capturedConfig.headers['X-Audit'], 'verified');
    });
  });

  describe('Neighboring HTTP Methods (GET, POST, PUT, PATCH)', () => {
    it('GET: forwards custom headers, timeout, and explicit query params', async () => {
      await apiService.get('/products', { page: 2, per_page: 25 }, {
        headers: { 'X-Cache-Control': 'no-cache' },
        timeout: 5000,
      });

      assert.ok(capturedConfig);
      assert.strictEqual(capturedConfig.url, '/products');
      assert.strictEqual(capturedConfig.method, 'get');
      assert.deepStrictEqual(capturedConfig.params, { page: 2, per_page: 25 });
      assert.strictEqual(capturedConfig.headers['X-Cache-Control'], 'no-cache');
      assert.strictEqual(capturedConfig.timeout, 5000);
    });

    it('GET: gives precedence to explicit params over config.params and preserves fallback', async () => {
      // 1. Explicit params overrides config.params
      await apiService.get('/products', { page: 1 }, {
        params: { page: 99, search: 'shoes' },
      });
      assert.deepStrictEqual(capturedConfig.params, { page: 1 });

      // 2. When explicit params is undefined, config.params is preserved
      await apiService.get('/products', undefined, {
        params: { filter: 'featured' },
      });
      assert.deepStrictEqual(capturedConfig.params, { filter: 'featured' });

      // 3. Configuration cannot override URL or method
      await apiService.get('/catalog', null, {
        url: '/override',
        method: 'post',
      });
      assert.strictEqual(capturedConfig.url, '/catalog');
      assert.strictEqual(capturedConfig.method, 'get');
    });

    it('POST: forwards custom headers, payload, and enforces precedence', async () => {
      // 1. Explicit data payload takes precedence
      await apiService.post('/orders', { items: [{ id: 1, qty: 2 }] }, {
        headers: { 'X-Idempotency-Key': 'idem-post-123' },
        data: { items: [] },
      });

      assert.strictEqual(capturedConfig.url, '/orders');
      assert.strictEqual(capturedConfig.method, 'post');
      assert.strictEqual(capturedConfig.headers['X-Idempotency-Key'], 'idem-post-123');
      const parsedBody = JSON.parse(capturedConfig.data);
      assert.deepStrictEqual(parsedBody, { items: [{ id: 1, qty: 2 }] });

      // 2. When explicit data is undefined, config.data is preserved
      await apiService.post('/audit-log', undefined, {
        data: { event: 'ping' },
      });
      assert.deepStrictEqual(JSON.parse(capturedConfig.data), { event: 'ping' });

      // 3. Configuration cannot override URL or method
      await apiService.post('/checkout', { step: 1 }, {
        url: '/malicious',
        method: 'get',
      });
      assert.strictEqual(capturedConfig.url, '/checkout');
      assert.strictEqual(capturedConfig.method, 'post');
    });

    it('PUT: forwards custom headers, payload, and enforces precedence', async () => {
      await apiService.put('/users/10', { name: 'Updated Name' }, {
        headers: { 'X-CSRF-Protection': 'active' },
        data: { name: 'Old Name' },
      });

      assert.strictEqual(capturedConfig.url, '/users/10');
      assert.strictEqual(capturedConfig.method, 'put');
      assert.strictEqual(capturedConfig.headers['X-CSRF-Protection'], 'active');
      assert.deepStrictEqual(JSON.parse(capturedConfig.data), { name: 'Updated Name' });

      // Configuration cannot override URL or method
      await apiService.put('/settings', { dark: true }, {
        url: '/bad',
        method: 'delete',
      });
      assert.strictEqual(capturedConfig.url, '/settings');
      assert.strictEqual(capturedConfig.method, 'put');
    });

    it('PATCH: forwards custom headers, payload, and enforces precedence', async () => {
      await apiService.patch('/variants/50', { stock: 15 }, {
        headers: { 'X-Requested-Source': 'admin-panel' },
        data: { stock: 0 },
      });

      assert.strictEqual(capturedConfig.url, '/variants/50');
      assert.strictEqual(capturedConfig.method, 'patch');
      assert.strictEqual(capturedConfig.headers['X-Requested-Source'], 'admin-panel');
      assert.deepStrictEqual(JSON.parse(capturedConfig.data), { stock: 15 });

      // Configuration cannot override URL or method
      await apiService.patch('/profile', { status: 'active' }, {
        url: '/bad',
        method: 'post',
      });
      assert.strictEqual(capturedConfig.url, '/profile');
      assert.strictEqual(capturedConfig.method, 'patch');
    });
  });
});

