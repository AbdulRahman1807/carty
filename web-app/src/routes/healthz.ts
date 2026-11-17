/**
 * GET /healthz: answers "ok" while the rendering server is up. A resource route (no component),
 * so only this loader runs: the check does not depend on the backend being reachable.
 */
export function loader() {
    return new Response('ok', {
        headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
    });
}
