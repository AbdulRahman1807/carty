import { createHmac, randomUUID } from 'node:crypto';
import type { BrowserContext, Cookie } from '@playwright/test';
import { JWT_SECRET } from './constants';

const AUTH_COOKIE = 'carty_auth_token';

type Claims = { exp: number; jti: string; [claim: string]: unknown };

const base64url = (value: string | Buffer) => Buffer.from(value).toString('base64url');

export const claimsOf = (token: string): Claims => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString());

// The browser's auth cookie (HttpOnly, so only the test can read it).
export async function authCookie(context: BrowserContext): Promise<Cookie> {
  const cookie = (await context.cookies()).find((c) => c.name === AUTH_COOKIE);
  if (!cookie) throw new Error('not signed in: no auth cookie');
  return cookie;
}

// The same token as it would be a day later: signed by the API's secret, but past its expiry.
// `forSession: false` points it at a session the API has never issued, as if it were revoked.
export async function ageSession(context: BrowserContext, { forSession = true } = {}) {
  const cookie = await authCookie(context);
  const claims = { ...claimsOf(cookie.value), exp: Math.floor(Date.now() / 1000) - 3600 };
  if (!forSession) claims.jti = randomUUID();

  const unsigned = `${base64url(JSON.stringify({ alg: 'HS256' }))}.${base64url(JSON.stringify(claims))}`;
  const signature = createHmac('sha256', JWT_SECRET).update(unsigned).digest('base64url');
  await context.addCookies([{ ...cookie, value: `${unsigned}.${signature}` }]);
}
