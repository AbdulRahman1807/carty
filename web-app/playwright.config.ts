import { defineConfig, devices } from '@playwright/test';
import { API_PORT, FAKE_RAZORPAY_PORT, FRONTEND_PORT, JWT_SECRET, RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET } from './e2e/constants';

// Browser tests for checkout: the real storefront (Vite dev server) and the real Rails API on a
// freshly seeded database, with Razorpay replaced by a local fake. Locally the API runs in the
// dev `backend` container, so `docker compose up -d db` first. Run with `npm run test:e2e`.
const shared = {
  API_PORT: String(API_PORT),
  FRONTEND_PORT: String(FRONTEND_PORT),
  FAKE_RAZORPAY_PORT: String(FAKE_RAZORPAY_PORT),
  RAZORPAY_KEY_ID,
  RAZORPAY_KEY_SECRET,
  JWT_SECRET_KEY: JWT_SECRET,
};

export default defineConfig({
  testDir: './e2e',
  globalTeardown: './e2e/global-teardown.ts',
  fullyParallel: false,
  workers: 1,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [['github'], ['html', { open: 'never' }]] : 'list',
  timeout: 60_000,
  expect: { timeout: 15_000 },
  use: {
    baseURL: `http://localhost:${FRONTEND_PORT}`,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [{ name: 'chromium', use: { ...devices['Desktop Chrome'] } }],
  webServer: [
    {
      command: 'node e2e/fake-razorpay.mjs',
      url: `http://localhost:${FAKE_RAZORPAY_PORT}/health`,
      env: shared,
      reuseExistingServer: false,
    },
    {
      command: 'bash e2e/start-backend.sh',
      url: `http://localhost:${API_PORT}/up`,
      env: shared,
      timeout: 240_000,
      reuseExistingServer: false,
      stdout: 'pipe',
    },
    {
      command: `npx react-router dev --port ${FRONTEND_PORT} --strictPort`,
      url: `http://localhost:${FRONTEND_PORT}`,
      env: {
        VITE_PROXY_TARGET: `http://localhost:${API_PORT}`,
        API_ORIGIN: `http://localhost:${API_PORT}`,
      },
      timeout: 120_000,
      reuseExistingServer: !process.env.CI,
    },
  ],
});
