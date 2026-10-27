import React, { useMemo } from 'react';
import DOMPurify from 'dompurify';

/**
 * Authoritative frontend HTML sanitization policy for product descriptions and rich text.
 * Strictly whitelists formatting tags while stripping scripts, event handlers, styles,
 * iframes, objects, SVGs, and dangerous URI schemes (javascript:, data:, vbscript:).
 */
export const ALLOWED_TAGS = [
    'p', 'br', 'strong', 'b', 'em', 'i', 'u', 's', 'strike',
    'ul', 'ol', 'li',
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
    'blockquote', 'hr',
    'a', 'span', 'div',
    'table', 'thead', 'tbody', 'tr', 'th', 'td'
];

export const ALLOWED_ATTR = [
    'href', 'title', 'target', 'rel', 'class', 'id'
];

export const ALLOWED_SCHEMES = ['http', 'https', 'mailto', 'tel'];

let purifyInstance: any = null;

export function getPurify(): any {
    if (purifyInstance) return purifyInstance;

    if (typeof window !== 'undefined') {
        purifyInstance = (DOMPurify as any).sanitize ? DOMPurify : (DOMPurify as any)(window);
    } else if ((globalThis as any).window) {
        purifyInstance = (DOMPurify as any)((globalThis as any).window);
    }

    if (purifyInstance && purifyInstance.addHook) {
        purifyInstance.addHook('afterSanitizeAttributes', (node: any) => {
            if (node.tagName === 'A') {
                const href = node.getAttribute('href');
                if (href) {
                    const trimmed = href.trim();
                    // Strip dangerous schemes and protocol-relative URLs (e.g. //attacker.com or /\attacker.com)
                    if (/^(javascript|data|vbscript):/i.test(trimmed) || /^[\\/]{2,}|^\/[\\/]/.test(trimmed)) {
                        node.removeAttribute('href');
                    }
                }
                if (node.getAttribute('target') === '_blank') {
                    node.setAttribute('rel', 'noopener noreferrer');
                }
            }
        });
    }

    return purifyInstance;
}

/**
 * Sanitizes rich-text HTML using DOMPurify with the strict ecommerce policy.
 */
export function sanitizeHtml(rawHtml: string | null | undefined): string {
    if (!rawHtml || typeof rawHtml !== 'string') {
        return '';
    }

    const purify = getPurify();
    if (purify && typeof purify.sanitize === 'function') {
        return purify.sanitize(rawHtml, {
            ALLOWED_TAGS,
            ALLOWED_ATTR,
            ADD_ATTR: ['target', 'rel'],
            ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto|tel):|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
            FORBID_TAGS: ['script', 'style', 'iframe', 'object', 'embed', 'svg', 'math', 'form', 'input'],
            FORBID_ATTR: ['onerror', 'onload', 'onclick', 'onmouseover', 'onfocus', 'style'],
        });
    }

    // Fail-closed security guarantee: if sanitizer is unavailable, do NOT pass unpurified markup
    return '';
}

/**
 * Strips all HTML markup, returning clean plain text.
 * Useful for card snippets, chat previews, and meta summaries.
 */
export function stripHtml(rawHtml: string | null | undefined): string {
    if (!rawHtml || typeof rawHtml !== 'string') {
        return '';
    }

    // Replace block-level closing tags with spaces before stripping to prevent word concatenation
    const formatted = rawHtml.replace(/<\/(?:p|div|h[1-6]|li|tr|th|td|blockquote|br)>/gi, ' ');

    const purify = getPurify();
    if (purify && typeof purify.sanitize === 'function') {
        const clean = purify.sanitize(formatted, {
            ALLOWED_TAGS: [],
            ALLOWED_ATTR: [],
        });
        return clean.replace(/\s+/g, ' ').trim();
    }

    return formatted.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim();
}

export interface SafeHtmlProps extends React.HTMLAttributes<HTMLElement> {
    html: string | null | undefined;
    as?: React.ElementType;
}

/**
 * SafeHtml Component
 * Safely renders rich text product descriptions without stored XSS vulnerabilities.
 */
export const SafeHtml: React.FC<SafeHtmlProps> = ({
    html,
    as: Component = 'div',
    className = '',
    ...rest
}) => {
    const cleanHtml = useMemo(() => sanitizeHtml(html), [html]);

    if (!cleanHtml) {
        return null;
    }

    return (
        <Component
            className={className}
            dangerouslySetInnerHTML={{ __html: cleanHtml }}
            {...rest}
        />
    );
};

export default SafeHtml;
