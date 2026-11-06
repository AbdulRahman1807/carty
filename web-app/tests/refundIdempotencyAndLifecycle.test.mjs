import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import PaymentAPI, { getRefundStorageKey, getStoredIntent, RefundStorageUnavailableError, clearRefundIntents } from '../src/api/payment.ts';
import { apiClient } from '../src/api/apiService.ts';

describe('PaymentAPI.refund Frontend Idempotency & Lifecycle Boundaries', () => {
  let mockStorage = {};
  let capturedRequests = [];
  let responseHandler = null;

  beforeEach(() => {
    mockStorage = {};
    capturedRequests = [];
    responseHandler = null;

    // Mock global localStorage with full Web Storage API methods
    globalThis.localStorage = {
      getItem: (key) => mockStorage[key] || null,
      setItem: (key, val) => { mockStorage[key] = String(val); },
      removeItem: (key) => { delete mockStorage[key]; },
      clear: () => { mockStorage = {}; },
      get length() { return Object.keys(mockStorage).length; },
      key: (i) => Object.keys(mockStorage)[i] || null,
    };

    // Intercept outbound Axios requests
    apiClient.defaults.adapter = async (config) => {
      const parsedBody = typeof config.data === 'string' ? JSON.parse(config.data) : config.data;
      capturedRequests.push({ config, body: parsedBody, headers: config.headers });

      if (responseHandler) {
        return responseHandler(config, parsedBody);
      }

      return {
        data: { success: true, message: 'Refund processed successfully', data: { status: 'processed', refund_id: 'rfnd_mock_123' } },
        status: 200,
        statusText: 'OK',
        headers: {},
        config,
      };
    };
  });

  it('HTTP 202 preserves intent key and status as pending_gateway without retiring from storage', async () => {
    responseHandler = (config, body) => ({
      data: {
        success: true,
        message: 'accepted',
        data: {
          operation_status: 'submitted',
          status: 'submitted',
          refund_id: 'rfnd_gw_pending_456',
        },
      },
      status: 202,
      statusText: 'Accepted',
      headers: {},
      config,
    });

    const res = await PaymentAPI.refund({ payment_id: 101, amount: 250.0 });
    assert.strictEqual(res.status, 202);

    const storageKey = getRefundStorageKey({ payment_id: 101 });
    const stored = getStoredIntent(storageKey);
    assert.ok(stored, 'Intent must remain preserved in storage on HTTP 202');
    assert.strictEqual(stored.status, 'pending_gateway');
    assert.strictEqual(stored.gateway_refund_id, 'rfnd_gw_pending_456');
    assert.strictEqual(stored.amount, 250.0);
    assert.ok(stored.idempotency_key.startsWith('rfnd_'));
  });

  it('retry after HTTP 202 reuses the exact same idempotency key and identical payload', async () => {
    // Attempt 1: returns HTTP 202
    responseHandler = (config) => ({
      data: { success: true, message: 'accepted', data: { operation_status: 'submitted', refund_id: 'rfnd_pend_1' } },
      status: 202,
      statusText: 'Accepted',
      headers: {},
      config,
    });

    await PaymentAPI.refund({ payment_id: 202, amount: 300.0, reason: 'Pending return' });
    const firstKey = capturedRequests[0].headers['Idempotency-Key'];
    assert.ok(firstKey);

    // Attempt 2: Retry of pending refund
    await PaymentAPI.refund({ payment_id: 202, amount: 300.0, reason: 'Pending return' });
    const secondKey = capturedRequests[1].headers['Idempotency-Key'];

    assert.strictEqual(secondKey, firstKey, 'Retry must reuse identical idempotency key');
    assert.strictEqual(capturedRequests[1].body.idempotency_key, firstKey);
    assert.strictEqual(capturedRequests[1].body.amount, 300.0);
  });

  it('attempting to alter refund amount for an unresolved intent throws error without making network call', async () => {
    // Pre-populate an unresolved pending intent
    const storageKey = getRefundStorageKey({ payment_id: 303 });
    mockStorage[storageKey] = JSON.stringify({
      idempotency_key: 'rfnd_active_key_12345',
      scope: storageKey,
      payment_id: 303,
      amount: 400.0,
      status: 'pending_gateway',
      created_at: Date.now(),
      updated_at: Date.now(),
    });

    await assert.rejects(
      async () => {
        // Attempt to call refund with different amount (₹500 instead of ₹400)
        await PaymentAPI.refund({ payment_id: 303, amount: 500.0 });
      },
      (err) => {
        assert.match(err.message, /Cannot alter refund amount for unresolved refund intent/);
        return true;
      }
    );

    assert.strictEqual(capturedRequests.length, 0, 'No HTTP request should be sent when mutation is blocked');
  });

  it('attempting to overwrite unresolved intent with a different explicit key throws error', async () => {
    const storageKey = getRefundStorageKey({ payment_id: 404 });
    mockStorage[storageKey] = JSON.stringify({
      idempotency_key: 'rfnd_existing_key_99999',
      scope: storageKey,
      payment_id: 404,
      amount: 150.0,
      status: 'pending_gateway',
      created_at: Date.now(),
      updated_at: Date.now(),
    });

    await assert.rejects(
      async () => {
        await PaymentAPI.refund({ payment_id: 404, amount: 150.0, idempotency_key: 'rfnd_different_key_888' });
      },
      (err) => {
        assert.match(err.message, /Cannot overwrite active refund intent/);
        return true;
      }
    );
  });

  it('HTTP 200 processed definitively retires intent, allowing subsequent legitimate partial refund', async () => {
    // Attempt 1: ₹200 refund completes definitively
    responseHandler = (config) => ({
      data: { success: true, message: 'Refund processed successfully', data: { status: 'processed', refund_id: 'rfnd_term_1' } },
      status: 200,
      statusText: 'OK',
      headers: {},
      config,
    });

    await PaymentAPI.refund({ payment_id: 505, amount: 200.0 });
    const firstKey = capturedRequests[0].headers['Idempotency-Key'];

    // Verify storage is retired upon definitive terminal completion
    const storageKey = getRefundStorageKey({ payment_id: 505 });
    assert.strictEqual(getStoredIntent(storageKey), null);

    // Attempt 2: Subsequent legitimate partial refund of ₹100
    await PaymentAPI.refund({ payment_id: 505, amount: 100.0 });
    const secondKey = capturedRequests[1].headers['Idempotency-Key'];

    assert.notStrictEqual(secondKey, firstKey, 'Subsequent partial refund must generate a new intent key');
    assert.strictEqual(capturedRequests[1].body.amount, 100.0);
  });

  it('payment_id and razorpay_order_id do not collide in storage keying', async () => {
    const payKey = getRefundStorageKey({ payment_id: 777 });
    const rzpKey = getRefundStorageKey({ razorpay_order_id: '777' });

    assert.strictEqual(payKey, 'carty_refund_intent_pay_777');
    assert.strictEqual(rzpKey, 'carty_refund_intent_rzp_777');
    assert.notStrictEqual(payKey, rzpKey, 'Numeric payment_id and string order_id must never collide');
  });

  it('missing identifiers throws error upfront without creating intent or dispatching request', async () => {
    await assert.rejects(
      async () => {
        await PaymentAPI.refund({ amount: 100.0 });
      },
      (err) => {
        assert.match(err.message, /Either payment_id or razorpay_order_id is required/);
        return true;
      }
    );
    assert.strictEqual(capturedRequests.length, 0);
  });

  it('fatal 422 client error retires stored intent so user can correct parameters', async () => {
    responseHandler = (config) => {
      const err = new Error('Request failed with status code 422');
      err.isAxiosError = true;
      err.response = { status: 422, data: { success: false, error: 'Refund amount exceeds balance' } };
      throw err;
    };

    await assert.rejects(async () => {
      await PaymentAPI.refund({ payment_id: 808, amount: 99999.0 });
    });

    const storageKey = getRefundStorageKey({ payment_id: 808 });
    assert.strictEqual(getStoredIntent(storageKey), null, 'Fatal 422 must retire stored intent to allow correction');
  });

  it('fails closed and aborts refund if persistent storage is completely unavailable (zero HTTP requests dispatched)', async () => {
    // Disable both localStorage and sessionStorage
    delete globalThis.localStorage;
    delete globalThis.sessionStorage;

    await assert.rejects(
      async () => {
        await PaymentAPI.refund({ payment_id: 909, amount: 150.0 });
      },
      (err) => {
        assert.ok(err instanceof RefundStorageUnavailableError, 'Must throw RefundStorageUnavailableError');
        assert.match(err.message, /Persistent browser storage/);
        return true;
      }
    );

    assert.strictEqual(capturedRequests.length, 0, 'Must NEVER dispatch HTTP request when storage is unavailable');
  });

  it('fails closed and aborts refund if storage setItem throws QuotaExceededError', async () => {
    // Mock localStorage throwing QuotaExceededError on setItem
    globalThis.localStorage = {
      getItem: () => null,
      setItem: () => {
        const err = new Error('The quota has been exceeded.');
        err.name = 'QuotaExceededError';
        throw err;
      },
      removeItem: () => {},
      clear: () => {},
    };

    await assert.rejects(
      async () => {
        await PaymentAPI.refund({ payment_id: 910, amount: 200.0 });
      },
      (err) => {
        assert.ok(err instanceof RefundStorageUnavailableError);
        assert.match(err.message, /Failed to persist refund idempotency intent/);
        return true;
      }
    );

    assert.strictEqual(capturedRequests.length, 0, 'Must NEVER dispatch HTTP request when storage write fails');
  });

  it('persists and scopes user_id and org_id inside StoredRefundIntent', async () => {
    responseHandler = (config) => ({
      data: { success: true, message: 'accepted', data: { operation_status: 'submitted', refund_id: 'rfnd_scoped_1' } },
      status: 202,
      statusText: 'Accepted',
      headers: {},
      config,
    });

    await PaymentAPI.refund({ payment_id: 911, amount: 250.0, user_id: 'usr_abc', org_id: 42 });

    const storageKey = getRefundStorageKey({ payment_id: 911 });
    const stored = getStoredIntent(storageKey);
    assert.ok(stored);
    assert.strictEqual(stored.user_id, 'usr_abc');
    assert.strictEqual(stored.org_id, 42);
    assert.strictEqual(stored.status, 'pending_gateway');
  });

  it('blocks different user from accessing or altering another user unresolved refund intent', async () => {
    const storageKey = getRefundStorageKey({ payment_id: 912 });
    mockStorage[storageKey] = JSON.stringify({
      idempotency_key: 'rfnd_user1_secret_key',
      scope: storageKey,
      payment_id: 912,
      user_id: 'usr_user1',
      org_id: 1,
      amount: 100.0,
      status: 'pending_gateway',
      created_at: Date.now(),
      updated_at: Date.now(),
    });

    // User 2 attempts to refund the same payment
    await assert.rejects(
      async () => {
        await PaymentAPI.refund({ payment_id: 912, user_id: 'usr_user2', amount: 100.0 });
      },
      (err) => {
        assert.match(err.message, /Cannot access or resume refund intent belonging to a different user/);
        return true;
      }
    );

    assert.strictEqual(capturedRequests.length, 0, 'No HTTP request dispatched for account-mismatched intent');
  });

  it('clears all stored refund intents when user logs out or clearAllRefundIntents is called', () => {
    mockStorage['carty_refund_intent_pay_1001'] = JSON.stringify({ idempotency_key: 'rfnd_1' });
    mockStorage['carty_refund_intent_pay_1002'] = JSON.stringify({ idempotency_key: 'rfnd_2' });
    mockStorage['other_app_key'] = 'preserve_this';

    const cleared = PaymentAPI.clearAllRefundIntents();
    assert.strictEqual(cleared, 2, 'Should clear exactly 2 refund intent keys');
    assert.strictEqual(mockStorage['carty_refund_intent_pay_1001'], undefined);
    assert.strictEqual(mockStorage['carty_refund_intent_pay_1002'], undefined);
    assert.strictEqual(mockStorage['other_app_key'], 'preserve_this', 'Non-refund storage must not be touched');
  });
});
