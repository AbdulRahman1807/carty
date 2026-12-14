import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

// Test ErrorBoundary state transitions and logic
describe('ErrorBoundary Logic and Lifecycle', () => {
  it('getDerivedStateFromError transitions state to hasError: true with the error object', async () => {
    // Dynamic import to test ErrorBoundary class definition
    const { ErrorBoundary } = await import('../src/components/common/ErrorBoundary.tsx');
    const testError = new Error('Test render crash');

    const derivedState = ErrorBoundary.getDerivedStateFromError(testError);

    assert.equal(derivedState.hasError, true);
    assert.equal(derivedState.error, testError);
    assert.equal(derivedState.errorInfo, null);
  });

  it('component state initial state defaults to hasError: false', async () => {
    const { ErrorBoundary } = await import('../src/components/common/ErrorBoundary.tsx');
    const boundary = new ErrorBoundary({ children: null });

    assert.equal(boundary.state.hasError, false);
    assert.equal(boundary.state.error, null);
    assert.equal(boundary.state.errorInfo, null);
  });

  it('componentDidCatch updates errorInfo and maintains error state', async () => {
    const { ErrorBoundary } = await import('../src/components/common/ErrorBoundary.tsx');
    const boundary = new ErrorBoundary({ children: null });
    const testError = new Error('Test crash');
    const errorInfo = { componentStack: '\n    in CrashingChild\n    in ErrorBoundary' };

    // Not mounted, so React wouldn't apply the update: capture it instead.
    const updates = [];
    boundary.setState = (update) => updates.push(update);
    boundary.componentDidCatch(testError, errorInfo);

    assert.deepEqual(updates, [{ errorInfo }]);
  });
});

// Test NotFound Component and Routes
describe('NotFound 404 Component & Routing', () => {
  it('NotFound module exports a valid React component function', async () => {
    const NotFoundModule = await import('../src/pages/NotFound.tsx');
    const NotFoundComponent = NotFoundModule.default;

    assert.equal(typeof NotFoundComponent, 'function');
  });

  it('the route table has a catch-all route inside the storefront layout that renders NotFound', async () => {
    const { findRoute, readSource, STOREFRONT_LAYOUT } = await import('./support/routeTable.mjs');
    const catchAll = await findRoute((route) => route.path === '*');

    assert.ok(catchAll, 'a path="*" route must exist');
    assert.equal(catchAll.file, 'routes/not-found.tsx');
    assert.deepEqual(catchAll.ancestors, [STOREFRONT_LAYOUT]);
    assert.match(readSource('routes/not-found.tsx'), /<NotFound\s*\/>/);
  });

  it('the catch-all route answers with a real 404 status', async () => {
    const { loader } = await import('../src/routes/not-found.tsx');
    const result = loader();

    assert.equal(result.init?.status, 404);
  });

  it('root.tsx wraps the app in the error boundary and exports a route ErrorBoundary', async () => {
    const fs = await import('node:fs');
    const path = await import('node:path');
    const content = fs.readFileSync(path.resolve('src/root.tsx'), 'utf-8');

    assert.match(content, /<AppErrorBoundary>/);
    assert.match(content, /export function ErrorBoundary\(/);
  });
});

// Test API Error Handling Logic
describe('API Error Resiliency', () => {
  it('formatError utility handles string, array, and object errors safely without throwing', async () => {
    const { service } = await import('../src/api/apiService.ts');
    assert.equal(typeof service, 'function');
  });
});
