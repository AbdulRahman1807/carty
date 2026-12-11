import { expect, test } from '@playwright/test';
import { openSignedIn, signIn } from './checkout';
import { OWNER } from './constants';

// F40: the owner has one place to see money problems: payments flagged for review and refund
// records that don't match Razorpay, and marks an anomaly resolved with a note. The API answers are
// stand-ins (the seeded store has none); the backend tests cover the real endpoints.
const REVIEW = {
  payment_id: 7, order_id: 3, order_number: 'ORD-REVIEW-1', amount: '1050.00', currency: 'INR', status: 'completed',
  duplicate_of_payment_id: null, requires_manual_review: true, financial_discrepancy: false,
  review_reason: 'late_payment_after_release', refundable_amount: '1050.00', created_at: '2026-12-10T10:00:00Z',
};
const ANOMALY = {
  id: 41, anomaly_type: 'unique_gateway_refund_id_collision', reason: 'Gateway refund ID rfnd_X1 is already claimed by RefundOperation #9',
  gateway_refund_id: 'rfnd_X1', orders: [{ id: 3, order_number: 'ORD-REVIEW-1' }, { id: 4, order_number: 'ORD-OTHER-2' }],
  created_at: '2026-12-10T11:00:00Z',
};

test('the owner sees what needs attention and marks an anomaly resolved with a note', async ({ page }) => {
  let anomalies = [ANOMALY];
  const resolved: unknown[] = [];
  await page.route('**/api/v1/admin/payment_reviews*', (route) =>
    route.fulfill({ json: { success: true, data: { data: [REVIEW], meta: {} } } }));
  await page.route('**/api/v1/admin/reconciliation_anomalies*', (route) =>
    route.fulfill({ json: { success: true, data: { data: anomalies, meta: {} } } }));
  await page.route('**/api/v1/admin/reconciliation_anomalies/41/resolve', (route) => {
    resolved.push(route.request().postDataJSON());
    anomalies = [];
    return route.fulfill({ json: { success: true, data: { id: 41 } } });
  });

  await signIn(page, OWNER);
  await openSignedIn(page, '/admin/dashboard');
  await page.getByRole('link', { name: 'Needs attention' }).click();
  await expect(page.getByRole('heading', { name: 'Needs attention', level: 1 })).toBeVisible();

  const reviews = page.getByRole('region', { name: /Payments to review/ });
  await expect(reviews).toContainText('Order ORD-REVIEW-1');
  await expect(reviews).toContainText('Paid after the order expired');

  const mismatches = page.getByRole('region', { name: /don't match Razorpay/ });
  await expect(mismatches).toContainText('Order ORD-REVIEW-1 and ORD-OTHER-2');
  await expect(mismatches).toContainText('Razorpay refund rfnd_X1');

  await mismatches.getByRole('button', { name: 'Mark refund rfnd_X1 resolved' }).click();
  const dialog = page.getByRole('dialog', { name: 'Mark resolved' });
  const save = dialog.getByRole('button', { name: 'Mark resolved' });
  await expect(save).toBeDisabled();
  await dialog.getByLabel('No action needed').check();
  await dialog.getByLabel('Note for the record').fill('Checked in Razorpay: the refund belongs to ORD-OTHER-2.');
  await save.click();

  await expect(dialog).toBeHidden();
  expect(resolved).toEqual([{ resolution_action: 'no_action_needed', notes: 'Checked in Razorpay: the refund belongs to ORD-OTHER-2.' }]);
  await expect(mismatches).toContainText('None.');
});
