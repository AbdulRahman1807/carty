import { randomBytes } from 'node:crypto';
import { PassThrough } from 'node:stream';
import type { EntryContext, HandleErrorFunction } from 'react-router';
import { createReadableStreamFromReadable } from '@react-router/node';
import { ServerRouter } from 'react-router';
import { isbot } from 'isbot';
import type { RenderToPipeableStreamOptions } from 'react-dom/server';
import { renderToPipeableStream } from 'react-dom/server';
import * as Sentry from '@sentry/react-router';
import { contentSecurityPolicy } from './lib/csp';
import { reportableError } from './lib/errorReporting';
import { SENTRY_DSN } from './lib/errorReporting.server';

/**
 * Renders each page on the server. This is React Router's default Node entry
 * (`npx react-router reveal entry.server`) with one addition: a Content-Security-Policy whose
 * per-request nonce lets the page's own inline scripts run (the router's hydration data and React's
 * streaming scripts) while any other inline script, such as one injected through a stored
 * description, is refused.
 */
export const streamTimeout = 5_000;

/**
 * Errors in loaders, actions and server rendering: logged as React Router does by default, and
 * reported when SENTRY_DSN is set. Requests the visitor abandoned are skipped.
 */
export const handleError: HandleErrorFunction = (error, { request }) => {
    if (request.signal.aborted) return;
    const reportable = reportableError(error);
    if (!reportable) return;
    console.error(reportable);
    Sentry.captureException(reportable, { mechanism: { type: 'react-router', handled: false } });
};

export default function handleRequest(
    request: Request,
    responseStatusCode: number,
    responseHeaders: Headers,
    routerContext: EntryContext,
) {
    const nonce = randomBytes(16).toString('base64');
    // Vite's development server injects its own inline scripts, so the policy is production-only.
    if (process.env.NODE_ENV === 'production') {
        responseHeaders.set('Content-Security-Policy', contentSecurityPolicy(nonce, SENTRY_DSN));
    }
    responseHeaders.set('Content-Type', 'text/html; charset=utf-8');

    // https://httpwg.org/specs/rfc9110.html#HEAD: the same headers as GET, without the body.
    if (request.method.toUpperCase() === 'HEAD') {
        return new Response(null, { status: responseStatusCode, headers: responseHeaders });
    }

    return new Promise((resolve, reject) => {
        let shellRendered = false;
        const userAgent = request.headers.get('user-agent');

        // Search engines and link previews get the complete page in one response rather than a stream.
        // https://react.dev/reference/react-dom/server/renderToPipeableStream#waiting-for-all-content-to-load-for-crawlers-and-static-generation
        const readyOption: keyof RenderToPipeableStreamOptions =
            (userAgent && isbot(userAgent)) || routerContext.isSpaMode ? 'onAllReady' : 'onShellReady';

        // Abort the rendering stream after `streamTimeout` so it has time to flush the rejected boundaries.
        let timeoutId: ReturnType<typeof setTimeout> | undefined = setTimeout(() => abort(), streamTimeout + 1000);

        const { pipe, abort } = renderToPipeableStream(
            <ServerRouter context={routerContext} url={request.url} nonce={nonce} />,
            {
                nonce,
                [readyOption]() {
                    shellRendered = true;
                    const body = new PassThrough({
                        final(callback) {
                            clearTimeout(timeoutId);
                            timeoutId = undefined;
                            callback();
                        },
                    });
                    const stream = createReadableStreamFromReadable(body);
                    pipe(body);

                    resolve(new Response(stream, { headers: responseHeaders, status: responseStatusCode }));
                },
                onShellError(error: unknown) {
                    reject(error);
                },
                onError(error: unknown) {
                    responseStatusCode = 500;
                    // Errors in the shell are rejected above and logged by React Router; log the rest.
                    if (shellRendered) {
                        console.error(error);
                        Sentry.captureException(error);
                    }
                },
            },
        );
    });
}
