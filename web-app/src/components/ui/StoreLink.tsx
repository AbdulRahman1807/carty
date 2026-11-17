import { AnchorHTMLAttributes, ReactNode } from 'react';
import { Link } from 'react-router-dom';

interface StoreLinkProps extends Omit<AnchorHTMLAttributes<HTMLAnchorElement>, 'href'> {
    /** A path on this store ("/collections/sale") or an https:// address (checked by the API). */
    href: string;
    children: ReactNode;
}

/**
 * A link set by the store team (banners, announcements, promotions): store paths navigate in
 * the app; outside addresses open in a new tab without access to this page.
 */
export default function StoreLink({ href, children, ...props }: StoreLinkProps) {
    if (href.startsWith('/') && !href.startsWith('//')) {
        return <Link to={href} {...props}>{children}</Link>;
    }
    return (
        <a href={href} target="_blank" rel="noopener noreferrer" {...props}>
            {children}
        </a>
    );
}
