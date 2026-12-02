// Fixed values shared by playwright.config.ts, the specs and backend-api/lib/tasks/e2e.rake.
export const FRONTEND_PORT = 5174;
export const API_PORT = 3100;
export const FAKE_RAZORPAY_PORT = 4010;

// Test-only Razorpay keys: the fake gateway accepts anything, and the stand-in checkout signs
// payments with this secret the way Razorpay does.
export const RAZORPAY_KEY_ID = 'rzp_test_e2e';
export const RAZORPAY_KEY_SECRET = 'e2e_secret';

// Seeded by `bin/rails e2e:seed`.
export const PRODUCT_PATH = '/products/e2e-tee';
export const PRODUCT_NAME = 'E2E Tee';
export const CUSTOMER = { email: 'e2e.customer@example.com', password: 'e2e-password-123' };
export const COUPON = 'E2E100';
