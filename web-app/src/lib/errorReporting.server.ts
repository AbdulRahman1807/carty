import * as Sentry from '@sentry/react-router';
import { SENTRY_OPTIONS } from './errorReporting';

/**
 * The storefront's DSN (blank turns reporting off). The server reports its own rendering errors
 * and hands the same DSN to shoppers' browsers in a <meta> tag (root.tsx), so one built image
 * works for any store.
 */
export const SENTRY_DSN = process.env.SENTRY_DSN?.trim() || null;

if (SENTRY_DSN) {
    Sentry.init({
        dsn: SENTRY_DSN,
        environment: process.env.SENTRY_ENVIRONMENT || process.env.NODE_ENV,
        ...SENTRY_OPTIONS,
    });
}
