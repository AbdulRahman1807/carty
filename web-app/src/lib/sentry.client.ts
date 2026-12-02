import type { ErrorInfo } from 'react';
import { init, sentryOnError } from '@sentry/react-router';
import { SENTRY_OPTIONS } from './errorReporting';

/** Starts the Sentry browser SDK (loaded on its own by entry.client.tsx) and returns the reporter. */
export function startSentry(dsn: string) {
    init({ dsn, ...SENTRY_OPTIONS });
    return (error: unknown, errorInfo?: ErrorInfo) => sentryOnError(error, { errorInfo });
}
