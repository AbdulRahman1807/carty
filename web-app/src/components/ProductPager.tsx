import { Link, useLocation } from 'react-router';
import { ChevronLeft, ChevronRight } from 'lucide-react';

interface ProductPagerProps {
    page: number;
    totalPages: number;
}

/**
 * Previous/next links for a product list. Real links with ?page=N (not buttons), so search
 * engines can follow them and each page has its own address.
 */
export default function ProductPager({ page, totalPages }: ProductPagerProps) {
    const location = useLocation();
    if (totalPages <= 1) return null;

    const hrefFor = (target: number) => {
        const params = new URLSearchParams(location.search);
        if (target <= 1) params.delete('page');
        else params.set('page', String(target));
        const query = params.toString();
        return `${location.pathname}${query ? `?${query}` : ''}`;
    };

    const linkClass = 'inline-flex items-center gap-1 px-4 py-2 rounded-lg border border-neutral-300 bg-white text-sm hover:bg-neutral-50';
    const disabledClass = 'inline-flex items-center gap-1 px-4 py-2 rounded-lg border border-neutral-200 bg-white text-sm text-neutral-400';

    return (
        <nav className="mt-10 flex items-center justify-center gap-4" aria-label="Pages">
            {page > 1 ? (
                <Link to={hrefFor(page - 1)} rel="prev" className={linkClass}><ChevronLeft className="w-4 h-4" /> Previous</Link>
            ) : (
                <span className={disabledClass} aria-disabled="true"><ChevronLeft className="w-4 h-4" /> Previous</span>
            )}
            <span className="text-sm text-neutral-600">Page {page} of {totalPages}</span>
            {page < totalPages ? (
                <Link to={hrefFor(page + 1)} rel="next" className={linkClass}>Next <ChevronRight className="w-4 h-4" /></Link>
            ) : (
                <span className={disabledClass} aria-disabled="true">Next <ChevronRight className="w-4 h-4" /></span>
            )}
        </nav>
    );
}
