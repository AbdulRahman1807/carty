import { useCallback, useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router';
import { BadgeCheck, Pencil, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import { useAuth } from '../../contexts/useAuth';
import { ROUTES } from '../../config/routes.constants';
import { reviewsApi, type Review, type ReviewEligibility, type ReviewsPage } from '../../api/reviews';
import { REJECTION_REASONS, REVIEW_RULES } from '../../lib/reviewRules';
import { apiErrorMessage } from '../../utils/apiError';
import Button from '../ui/Button';
import Input from '../ui/Input';
import ConfirmDialog from '../ui/ConfirmDialog';
import StarRating from './StarRating';
import StarInput from './StarInput';

const BODY_LIMIT = 5000;

// A fixed time zone, so the server-rendered date is the one the browser shows.
const formatDate = (iso: string) =>
    new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' });

interface ReviewFormProps {
    /** The review being edited; none for a new one. */
    review: Review | null;
    productId: number | string;
    onSaved: (review: Review) => void;
    onCancel: () => void;
}

function ReviewForm({ review, productId, onSaved, onCancel }: ReviewFormProps) {
    const [rating, setRating] = useState(review?.rating ?? 0);
    const [title, setTitle] = useState(review?.title ?? '');
    const [body, setBody] = useState(review?.body ?? '');
    const [error, setError] = useState<string | null>(null);
    const [saving, setSaving] = useState(false);

    const submit = async (e: React.FormEvent) => {
        e.preventDefault();
        if (rating < 1) return setError('Choose a star rating.');
        if (!body.trim()) return setError('Tell others what you thought of it.');
        setError(null);
        setSaving(true);
        try {
            const input = { rating, title: title.trim(), body: body.trim() };
            const saved = review ? await reviewsApi.update(productId, review.id, input) : await reviewsApi.create(productId, input);
            toast.success("Thanks! Your review will appear once it's been checked.");
            onSaved(saved);
        } catch (err: unknown) {
            setError(apiErrorMessage(err, "We couldn't save your review. Please try again."));
        } finally {
            setSaving(false);
        }
    };

    return (
        <form onSubmit={submit} className="space-y-4 rounded-2xl border border-gray-200 bg-white p-5">
            <div>
                <p className="text-sm font-semibold text-gray-800 mb-1">Your rating</p>
                <StarInput value={rating} onChange={setRating} label="Your rating" />
            </div>
            <Input label="Headline (optional)" value={title} onChange={(e) => setTitle(e.target.value)} maxLength={255} placeholder="What stood out?" />
            <div className="space-y-1.5">
                <label htmlFor="review-body" className="block text-sm font-medium text-gray-700">Your review</label>
                <textarea
                    id="review-body"
                    value={body}
                    onChange={(e) => setBody(e.target.value)}
                    maxLength={BODY_LIMIT}
                    rows={5}
                    placeholder="How is the quality, fit and value? Please don't include phone numbers or addresses."
                    className="w-full rounded-xl border border-gray-300 px-3.5 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-indigo-500"
                />
                <p className="text-right text-xs text-gray-400">{body.length} / {BODY_LIMIT}</p>
            </div>
            {review && (
                <p className="text-xs text-gray-500">
                    Editing sends your review back to be checked again, and it says "Edited" once it's shown.
                </p>
            )}
            {error && <p role="alert" className="text-sm text-red-600">{error}</p>}
            <div className="flex gap-3">
                <Button type="submit" isLoading={saving} disabled={saving}>{review ? 'Save changes' : 'Submit review'}</Button>
                <Button type="button" variant="outline" onClick={onCancel} disabled={saving}>Cancel</Button>
            </div>
        </form>
    );
}

interface ProductReviewsProps {
    /** The product's id, which the reviews API takes. */
    productId: number | string;
    /** The first page of approved reviews, loaded on the server; null if that failed. */
    initial: ReviewsPage | null;
}

/**
 * A product's reviews: the rating summary, who can write one and how it's checked, the
 * shopper's own review and its status, and the published reviews, newest first.
 */
export default function ProductReviews({ productId, initial }: ProductReviewsProps) {
    const { isAuthenticated, isLoading: authLoading } = useAuth();
    const location = useLocation();
    const [reviews, setReviews] = useState<Review[]>(initial?.data ?? []);
    const [meta, setMeta] = useState(initial?.meta ?? null);
    const [loadingMore, setLoadingMore] = useState(false);
    const [eligibility, setEligibility] = useState<ReviewEligibility | null>(null);
    const [writing, setWriting] = useState(false);
    const [confirmingDelete, setConfirmingDelete] = useState(false);
    const [deleting, setDeleting] = useState(false);

    const loadEligibility = useCallback(async () => {
        try {
            setEligibility(await reviewsApi.eligibility(productId));
        } catch {
            setEligibility(null); // The form is a convenience; the reviews themselves still show.
        }
    }, [productId]);

    useEffect(() => {
        if (authLoading) return;
        if (!isAuthenticated) {
            setEligibility({ can_review: false, reason: 'not_signed_in', message: null, review: null });
            return;
        }
        loadEligibility();
    }, [authLoading, isAuthenticated, loadEligibility]);

    const loadMore = async () => {
        if (!meta) return;
        setLoadingMore(true);
        try {
            const next = await reviewsApi.list(productId, meta.current_page + 1);
            setReviews((current) => [...current, ...next.data]);
            setMeta(next.meta);
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't load more reviews"));
        } finally {
            setLoadingMore(false);
        }
    };

    const removeOwnReview = async () => {
        const own = eligibility?.review;
        if (!own) return;
        setDeleting(true);
        try {
            await reviewsApi.remove(productId, own.id);
            toast.success('Your review was deleted');
            setConfirmingDelete(false);
            setReviews((current) => current.filter((review) => review.id !== own.id));
            await loadEligibility();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't delete your review"));
        } finally {
            setDeleting(false);
        }
    };

    const aggregates = meta?.rating_aggregates;
    const total = aggregates?.reviews_count ?? 0;
    const own = eligibility?.review ?? null;

    return (
        <section id="reviews" aria-labelledby="reviews-heading" className="mt-16 border-t border-gray-100 pt-12 scroll-mt-24">
            <h2 id="reviews-heading" className="text-2xl font-bold text-gray-900 tracking-tight mb-8">Customer reviews</h2>

            <div className="grid gap-10 lg:grid-cols-12">
                <div className="lg:col-span-4 space-y-6">
                    {total > 0 && aggregates ? (
                        <div>
                            <div className="flex items-end gap-3">
                                <span className="text-5xl font-bold text-gray-900">{aggregates.average_rating.toFixed(1)}</span>
                                <div className="pb-1.5">
                                    <StarRating value={aggregates.average_rating} size={20} />
                                    <p className="text-sm text-gray-500">{total} {total === 1 ? 'review' : 'reviews'}</p>
                                </div>
                            </div>
                            <ul className="mt-5 space-y-2" aria-label="Reviews by rating">
                                {[5, 4, 3, 2, 1].map((stars) => {
                                    const count = aggregates.rating_distribution[String(stars)] ?? 0;
                                    return (
                                        <li key={stars} className="flex items-center gap-3 text-sm text-gray-600">
                                            <span className="w-12 shrink-0">{stars} {stars === 1 ? 'star' : 'stars'}</span>
                                            <span className="h-2 flex-1 overflow-hidden rounded-full bg-gray-100">
                                                <span className="block h-full bg-amber-400" style={{ width: `${(count / total) * 100}%` }} />
                                            </span>
                                            <span className="w-8 shrink-0 text-right">{count}</span>
                                        </li>
                                    );
                                })}
                            </ul>
                        </div>
                    ) : (
                        <p className="text-gray-500">No reviews yet.</p>
                    )}

                    <details className="rounded-xl border border-gray-200 bg-gray-50 p-4 text-sm text-gray-600">
                        <summary className="cursor-pointer font-semibold text-gray-800">How reviews work</summary>
                        <ul className="mt-3 list-disc space-y-1.5 pl-5">
                            {REVIEW_RULES.map((rule) => <li key={rule}>{rule}</li>)}
                        </ul>
                    </details>
                </div>

                <div className="lg:col-span-8 space-y-8">
                    {/* Write, or see your own review */}
                    {writing ? (
                        <ReviewForm
                            review={own}
                            productId={productId}
                            onCancel={() => setWriting(false)}
                            onSaved={(saved) => {
                                setWriting(false);
                                // An edit takes a published review off the list until it's checked again.
                                setReviews((current) => current.filter((review) => review.id !== saved.id));
                                setEligibility({ can_review: false, reason: 'already_reviewed', message: null, review: saved });
                            }}
                        />
                    ) : own ? (
                        <div className="rounded-2xl border border-indigo-100 bg-indigo-50/50 p-5">
                            <div className="flex items-start justify-between gap-3">
                                <div>
                                    <p className="text-sm font-bold text-gray-900">Your review</p>
                                    <StarRating value={own.rating} />
                                </div>
                                <div className="flex gap-1">
                                    <button type="button" onClick={() => setWriting(true)} className="inline-flex items-center gap-1 rounded-lg px-2.5 py-1.5 text-sm font-semibold text-indigo-700 hover:bg-indigo-100">
                                        <Pencil className="h-4 w-4" /> Edit
                                    </button>
                                    <button type="button" onClick={() => setConfirmingDelete(true)} className="inline-flex items-center gap-1 rounded-lg px-2.5 py-1.5 text-sm font-semibold text-red-600 hover:bg-red-50">
                                        <Trash2 className="h-4 w-4" /> Delete
                                    </button>
                                </div>
                            </div>
                            {own.title && <p className="mt-2 font-semibold text-gray-900">{own.title}</p>}
                            <p className="mt-1 whitespace-pre-line text-sm text-gray-700">{own.body}</p>
                            <p className="mt-3 text-sm font-medium" role="status">
                                {own.status === 'pending' && <span className="text-amber-700">Waiting to be checked. It will appear below once it has been.</span>}
                                {own.status === 'approved' && <span className="text-emerald-700">Published.</span>}
                                {own.status === 'rejected' && (
                                    <span className="text-red-700">
                                        Not published: {own.rejection_reason ? REJECTION_REASONS[own.rejection_reason] : 'it breaks the review rules'}. You can edit it and send it back to be checked.
                                    </span>
                                )}
                            </p>
                        </div>
                    ) : eligibility?.can_review ? (
                        <div className="rounded-2xl border border-gray-200 bg-white p-5 flex flex-wrap items-center justify-between gap-3">
                            <p className="text-sm text-gray-700">You've received this product. Tell others what you thought.</p>
                            <Button onClick={() => setWriting(true)}>Write a review</Button>
                        </div>
                    ) : eligibility?.reason === 'not_signed_in' ? (
                        <p className="text-sm text-gray-600">
                            <Link to={ROUTES.LOGIN} state={{ from: { pathname: location.pathname } }} className="font-semibold text-indigo-600 hover:underline">Sign in</Link>
                            {' '}to review this product, if you've bought it.
                        </p>
                    ) : eligibility?.message ? (
                        <p className="text-sm text-gray-600">{eligibility.message}</p>
                    ) : null}

                    {/* Published reviews */}
                    {reviews.length > 0 && (
                        <ul className="divide-y divide-gray-100">
                            {reviews.map((review) => (
                                <li key={review.id} className="py-6 first:pt-0">
                                    <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
                                        <StarRating value={review.rating} />
                                        {review.title && <span className="font-semibold text-gray-900">{review.title}</span>}
                                    </div>
                                    <p className="mt-1 text-xs text-gray-500">
                                        {review.customer_name} · {formatDate(review.created_at)}
                                        {review.edited_at && <span> · Edited {formatDate(review.edited_at)}</span>}
                                    </p>
                                    {review.is_verified_purchase && (
                                        <p className="mt-1 inline-flex items-center gap-1 text-xs font-semibold text-emerald-700">
                                            <BadgeCheck className="h-3.5 w-3.5" /> Verified purchase
                                        </p>
                                    )}
                                    <p className="mt-3 whitespace-pre-line text-sm leading-relaxed text-gray-700">{review.body}</p>
                                </li>
                            ))}
                        </ul>
                    )}
                    {meta && meta.current_page < meta.total_pages && (
                        <Button variant="outline" onClick={loadMore} isLoading={loadingMore} disabled={loadingMore}>Show more reviews</Button>
                    )}
                </div>
            </div>

            <ConfirmDialog
                isOpen={confirmingDelete}
                onClose={() => setConfirmingDelete(false)}
                onConfirm={removeOwnReview}
                isLoading={deleting}
                variant="danger"
                title="Delete your review?"
                message="It will be removed, and you can write a new one."
                confirmText="Delete"
            />
        </section>
    );
}
