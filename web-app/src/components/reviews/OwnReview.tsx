import { Pencil, Trash2 } from 'lucide-react';
import type { Review } from '../../api/reviews';
import { REJECTION_REASONS } from '../../lib/reviewRules';
import StarRating from './StarRating';

interface OwnReviewProps {
    review: Review;
    onEdit: () => void;
    onDelete: () => void;
}

/** The shopper's own review with where it stands: waiting, published, or rejected with the reason. */
export default function OwnReview({ review, onEdit, onDelete }: OwnReviewProps) {
    return (
        <div className="rounded-2xl border border-indigo-100 bg-indigo-50/50 p-5">
            <div className="flex items-start justify-between gap-3">
                <div>
                    <p className="text-sm font-bold text-gray-900">Your review</p>
                    <StarRating value={review.rating} />
                </div>
                <div className="flex gap-1">
                    <button type="button" onClick={onEdit} className="inline-flex items-center gap-1 rounded-lg px-2.5 py-1.5 text-sm font-semibold text-indigo-700 hover:bg-indigo-100">
                        <Pencil className="h-4 w-4" /> Edit
                    </button>
                    <button type="button" onClick={onDelete} className="inline-flex items-center gap-1 rounded-lg px-2.5 py-1.5 text-sm font-semibold text-red-600 hover:bg-red-50">
                        <Trash2 className="h-4 w-4" /> Delete
                    </button>
                </div>
            </div>
            {review.title && <p className="mt-2 font-semibold text-gray-900">{review.title}</p>}
            <p className="mt-1 whitespace-pre-line text-sm text-gray-700">{review.body}</p>
            <p className="mt-3 text-sm font-medium" role="status">
                {review.status === 'pending' && <span className="text-amber-700">Waiting to be checked. It will be shown on the product page once it has been.</span>}
                {review.status === 'approved' && <span className="text-emerald-700">Published.</span>}
                {review.status === 'rejected' && (
                    <span className="text-red-700">
                        {review.rejection_reason === 'author_requested_removal'
                            ? 'Not published, as you asked.'
                            : <>Not published: {review.rejection_reason ? REJECTION_REASONS[review.rejection_reason] : 'it breaks the review rules'}. You can edit it and send it back to be checked.</>}
                    </span>
                )}
            </p>
        </div>
    );
}
