import React, { useMemo } from 'react';
import { sanitizeHtml } from '../../lib/sanitizeHtml';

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
