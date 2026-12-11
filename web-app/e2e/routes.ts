import type { Page } from '@playwright/test';

// A mocked route can still be answering a request the page sent as the test finished (a list read
// again after the last check). Its handler then fails as the page closes ("Test ended", "Response
// has been disposed"), and the error fails this test or, arriving late, whichever test runs next in
// the worker. Use as test.afterEach(releaseRoutes) in every spec whose mocks call route.fetch: the
// routes are removed first, and what their running handlers do next is ignored.
export const releaseRoutes = ({ page }: { page: Page }) => page.unrouteAll({ behavior: 'ignoreErrors' });
