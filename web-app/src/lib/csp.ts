/**
 * The storefront's Content-Security-Policy, sent with every server-rendered page (entry.server.tsx).
 *
 * Scripts: the site's own files, the inline scripts carrying this request's nonce, and Razorpay's
 * checkout. Styles allow inline styles because the theme colours are set in a style attribute.
 * Images may come from any HTTPS host (product images can be served from a CDN).
 */
export function contentSecurityPolicy(nonce: string): string {
    const directives: Record<string, string[]> = {
        'default-src': ["'self'"],
        'script-src': ["'self'", `'nonce-${nonce}'`, 'https://checkout.razorpay.com', 'https://cdn.razorpay.com'],
        'frame-src': ["'self'", 'https://api.razorpay.com'],
        'style-src': ["'self'", "'unsafe-inline'", 'https://fonts.googleapis.com'],
        'font-src': ["'self'", 'https://fonts.gstatic.com', 'data:'],
        'img-src': ["'self'", 'data:', 'blob:', 'https:'],
        'connect-src': ["'self'", 'https://lumberjack.razorpay.com', 'https://api.razorpay.com'],
        'frame-ancestors': ["'self'"],
        'base-uri': ["'self'"],
        'form-action': ["'self'"],
        'object-src': ["'none'"],
    };
    return Object.entries(directives).map(([name, values]) => `${name} ${values.join(' ')}`).join('; ');
}
