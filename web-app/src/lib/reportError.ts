import type { ErrorInfo } from 'react';

/**
 * Sends an error to error reporting from anywhere in the browser. The Sentry SDK loads in its own
 * chunk once the page has started (entry.client.tsx), so the storefront's page bundles don't
 * carry it; errors that happen before it is ready wait here, and are dropped if reporting is off.
 */
type Reporter = (error: unknown, errorInfo?: ErrorInfo) => void;

let state: 'starting' | 'off' | Reporter = 'starting';
const waiting: [unknown, ErrorInfo | undefined][] = [];

export function reportError(error: unknown, errorInfo?: ErrorInfo): void {
    if (typeof state === 'function') state(error, errorInfo);
    else if (state === 'starting' && waiting.length < 20) waiting.push([error, errorInfo]);
}

/** Called once by entry.client.tsx: the reporter, or null when reporting is off. */
export function setReporter(reporter: Reporter | null): void {
    state = reporter ?? 'off';
    const queued = waiting.splice(0);
    if (reporter) queued.forEach(([error, errorInfo]) => reporter(error, errorInfo));
}
