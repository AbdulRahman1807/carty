// Error reporting (Sentry): what is sent, what is filtered out, and what is never reported.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { scrubUrl, scrubEvent, reportableError, SENTRY_OPTIONS } = await import('../src/lib/errorReporting.ts');

describe('error reporting', () => {
    it('filters one-time tokens out of page and API URLs', () => {
        assert.equal(scrubUrl('https://shop.test/review-order/abc.def'), 'https://shop.test/review-order/[Filtered]');
        assert.equal(scrubUrl('/reset-password/t1?x=1'), '/reset-password/[Filtered]?x=1');
        assert.equal(scrubUrl('/accept-invite/t2'), '/accept-invite/[Filtered]');
        assert.equal(scrubUrl('/verify-email/t3'), '/verify-email/[Filtered]');
        assert.equal(scrubUrl('/api/v1/order_reviews/t4/reviews/9'), '/api/v1/order_reviews/[Filtered]/reviews/9');
        assert.equal(scrubUrl('/api/v1/passwords/t5'), '/api/v1/passwords/[Filtered]');
        assert.equal(scrubUrl('/api/v1/team_invitations/t6'), '/api/v1/team_invitations/[Filtered]');
        assert.equal(scrubUrl('/products/blue-tee'), '/products/blue-tee');
    });

    it('scrubs the page URL, the transaction and breadcrumb URLs of an event', () => {
        const event = scrubEvent({
            request: { url: 'https://shop.test/verify-email/tok' },
            transaction: '/verify-email/tok',
            breadcrumbs: [
                { category: 'navigation', data: { from: '/accept-invite/a', to: '/reset-password/b' } },
                { category: 'fetch', data: { url: '/api/v1/order_reviews/c', method: 'GET' } },
                { category: 'ui.click' },
            ],
        });
        assert.equal(event.request.url, 'https://shop.test/verify-email/[Filtered]');
        assert.equal(event.transaction, '/verify-email/[Filtered]');
        assert.deepEqual(event.breadcrumbs[0].data, { from: '/accept-invite/[Filtered]', to: '/reset-password/[Filtered]' });
        assert.deepEqual(event.breadcrumbs[1].data, { url: '/api/v1/order_reviews/[Filtered]', method: 'GET' });
    });

    it('collects nothing about the shopper', () => {
        assert.equal(SENTRY_OPTIONS.sendDefaultPii, false);
        assert.deepEqual(SENTRY_OPTIONS.dataCollection, {
            userInfo: false, cookies: false, httpHeaders: false, httpBodies: [], urlQueryParams: false,
        });
    });

    it('does not report responses a page throws on purpose (404, coming soon)', () => {
        // The shape React Router gives a response thrown by a loader (isRouteErrorResponse).
        const thrown = (data, status, error) => ({ status, statusText: '', internal: false, data, ...(error && { error }) });
        assert.equal(reportableError(thrown('Not found', 404)), null);
        assert.equal(reportableError(thrown({ comingSoon: {} }, 503)), null);
        const bug = new TypeError('x is undefined');
        assert.equal(reportableError(bug), bug);
        // React Router wraps some unexpected errors in a 500 response; the error inside is reported.
        assert.equal(reportableError(thrown('', 500, bug)), bug);
    });
});

describe('reportError before the SDK has loaded', () => {
    it('queues errors, then sends them once the reporter is ready', async () => {
        const { reportError, setReporter } = await import(`../src/lib/reportError.ts?ready=${Date.now()}`);
        const sent = [];
        reportError(new Error('early'));
        setReporter((error) => sent.push(error.message));
        reportError(new Error('later'));
        assert.deepEqual(sent, ['early', 'later']);
    });

    it('drops them when reporting is off', async () => {
        const { reportError, setReporter } = await import(`../src/lib/reportError.ts?off=${Date.now()}`);
        reportError(new Error('early'));
        setReporter(null);
        assert.doesNotThrow(() => reportError(new Error('later')));
    });
});
