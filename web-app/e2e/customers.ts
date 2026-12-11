import { expect, type APIRequestContext } from '@playwright/test';
import { randomUUID } from 'node:crypto';

export type Account = { email: string; password: string; name: string };

// A new customer, signed up through the API, for a spec that changes what a customer has (saved
// addresses, wishlist, reports, orders). Each test gets its own, so it doesn't depend on which
// specs ran before it or how often it runs; the seeded CUSTOMER is left for specs that only read.
export async function newCustomer(request: APIRequestContext, name = 'E2E Shopper'): Promise<Account> {
  const account = { email: `e2e.shopper.${randomUUID()}@example.com`, password: 'e2e-password-123', name };
  const response = await request.post('/api/v1/signup', {
    data: { user: { email_address: account.email, password: account.password, password_confirmation: account.password, name } },
  });
  expect(response.ok(), (await response.text()).slice(0, 300)).toBe(true);
  return account;
}
