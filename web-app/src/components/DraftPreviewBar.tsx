import { Link } from 'react-router';
import { Eye } from 'lucide-react';
import { useAuth } from '../contexts/AuthContext';
import { ROUTES } from '../config/routes.constants';

/**
 * Shown above the storefront while it is a draft and someone from the store team is looking at
 * it: what they see is a private preview, and the public sees "coming soon".
 */
export default function DraftPreviewBar() {
    const { isOwner } = useAuth();
    return (
        <div className="bg-amber-50 border-b border-amber-200 text-amber-900 text-sm" role="status">
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-2 flex flex-wrap items-center justify-center gap-x-2 gap-y-1 text-center">
                <Eye className="w-4 h-4 shrink-0" aria-hidden="true" />
                <span>Preview: this store isn’t published yet. Visitors see a “coming soon” page.</span>
                {isOwner && (
                    <Link to={`${ROUTES.ADMIN_SETTINGS}?tab=status`} className="font-semibold underline underline-offset-2 hover:text-amber-950">
                        Publish the store
                    </Link>
                )}
            </div>
        </div>
    );
}
