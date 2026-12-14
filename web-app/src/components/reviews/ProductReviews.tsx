import { lazy, Suspense, useRef, useState } from 'react';
import { Link, useLocation } from 'react-router';
import { BadgeCheck } from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { toast } from 'react-toastify/unstyled';
import { useAuth } from '../../contexts/useAuth';
import { ROUTES } from '../../config/routes.constants';
import { reviewsApi, type Review, type ReviewEligibility, type ReviewListOptions, type ReviewsPage } from '../../api/reviews';
import { REVIEW_RULES } from '../../lib/reviewRules';
import { apiErrorMessage } from '../../utils/apiError';
import Button from '../ui/Button';
import ConfirmDialog from '../ui/ConfirmDialog';
import StarRating from './StarRating';
import OwnReview from './OwnReview';
import ReviewForm from './ReviewForm';

// Only needed once someone reports a review.
const ReportReviewDialog = lazy(() => import('./ReportReviewDialog'));

// A fixed time zone, so the server-rendered date is the one the browser shows.
const formatDate = (iso: string) =>
    new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' });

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
const NOT_SIGNED_IN: ReviewEligibility = { can_review: false, reason: 'not_signed_in', message: null, review: null };

export default function ProductReviews({ productId, initial }: ProductReviewsProps) {
    const { isAuthenticated, isLoading: authLoading } = useAuth();
    const location = useLocation();
    const [reviews, setReviews] = useState<Review[]>(initial?.data ?? []);
    const [meta, setMeta] = useState(initial?.meta ?? null);
    const [loadingMore, setLoadingMore] = useState(false);
    const [listOptions, setListOptions] = useState<ReviewListOptions>({});
    const [relisting, setRelisting] = useState(false);
    // The latest sort/filter request: an older one answering after it is ignored.
    const listRequest = useRef(0);
    const [reportingId, setReportingId] = useState<number | null>(null);
    const [writing, setWriting] = useState(false);
    const [confirmingDelete, setConfirmingDelete] = useState(false);
    const [deleting, setDeleting] = useState(false);

    // Whether this shopper may review the product, and their review if they wrote one.
    const queryClient = useQueryClient();
    const eligibilityKey = ['account', 'review-eligibility', String(productId)];
    const { data: signedInEligibility = null, refetch: refetchEligibility } = useQuery({
        queryKey: eligibilityKey,
        // The form is a convenience; the reviews themselves still show if this can't be read.
        queryFn: () => reviewsApi.eligibility(productId).catch(() => null),
        enabled: !authLoading && isAuthenticated,
    });
    const eligibility: ReviewEligibility | null = authLoading ? null : isAuthenticated ? signedInEligibility : NOT_SIGNED_IN;
    const setEligibility = (next: ReviewEligibility) => queryClient.setQueryData(eligibilityKey, next);
    const loadEligibility = async () => {
        await refetchEligibility();
    };

    const loadMore = async () => {
        if (!meta) return;
        setLoadingMore(true);
        try {
            const next = await reviewsApi.list(productId, meta.current_page + 1, listOptions);
            setReviews((current) => [...current, ...next.data]);
            setMeta(next.meta);
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't load more reviews"));
        } finally {
            setLoadingMore(false);
        }
    };

    // Sorting or filtering starts the list again from the first page.
    const changeListOptions = async (options: ReviewListOptions) => {
        const request = ++listRequest.current;
        setListOptions(options);
        setRelisting(true);
        try {
            const first = await reviewsApi.list(productId, 1, options);
            if (request !== listRequest.current) return;
            setReviews(first.data);
            setMeta(first.meta);
        } catch (err: unknown) {
            if (request !== listRequest.current) return;
            toast.error(apiErrorMessage(err, "Couldn't load the reviews"));
        } finally {
            if (request === listRequest.current) setRelisting(false);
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
                    ) : meta ? (
                        <p className="text-gray-500">No reviews yet.</p>
                    ) : (
                        // The page was rendered without them: that isn't the same as having none.
                        <div role="alert" className="text-gray-600">
                            <p>Reviews couldn’t be loaded.</p>
                            <button type="button" onClick={() => changeListOptions(listOptions)} disabled={relisting} className="mt-2 font-semibold text-primary-700 underline">
                                Try again
                            </button>
                        </div>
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
                            submit={(input) => (own ? reviewsApi.update(productId, own.id, input) : reviewsApi.create(productId, input))}
                            onCancel={() => setWriting(false)}
                            onSaved={(saved) => {
                                setWriting(false);
                                // An edit takes a published review off the list until it's checked again.
                                setReviews((current) => current.filter((review) => review.id !== saved.id));
                                setEligibility({ can_review: false, reason: 'already_reviewed', message: null, review: saved });
                            }}
                        />
                    ) : own ? (
                        <OwnReview review={own} onEdit={() => setWriting(true)} onDelete={() => setConfirmingDelete(true)} />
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
                    {total > 0 && (
                        <div className="flex flex-wrap items-center justify-between gap-3">
                            <label className="flex items-center gap-2 text-sm text-gray-700">
                                <input
                                    type="checkbox"
                                    checked={listOptions.minRating === 4}
                                    onChange={(e) => changeListOptions({ ...listOptions, minRating: e.target.checked ? 4 : undefined })}
                                    className="h-4 w-4 rounded border-gray-300"
                                />
                                4 stars and up
                            </label>
                            <label className="flex items-center gap-2 text-sm text-gray-700">
                                Sort reviews
                                <select
                                    value={listOptions.sort ?? 'newest'}
                                    onChange={(e) => changeListOptions({ ...listOptions, sort: e.target.value as ReviewListOptions['sort'] })}
                                    className="rounded-lg border border-gray-200 bg-white px-2 py-1.5 text-sm"
                                >
                                    <option value="newest">Newest</option>
                                    <option value="highest">Highest rated</option>
                                    <option value="lowest">Lowest rated</option>
                                </select>
                            </label>
                        </div>
                    )}
                    {total > 0 && reviews.length === 0 && !relisting && (
                        <p className="text-sm text-gray-500">No reviews match.</p>
                    )}
                    {reviews.length > 0 && (
                        <ul aria-label="Published reviews" className={`divide-y divide-gray-100 ${relisting ? 'opacity-50' : ''}`}>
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
                                    {review.reply_body && (
                                        <div className="mt-3 rounded-lg bg-gray-50 p-3 text-sm text-gray-700">
                                            <p className="text-xs font-semibold text-gray-900">
                                                Reply from {review.reply_author ?? 'the store'}
                                                {review.replied_at && <span className="font-normal text-gray-500"> · {formatDate(review.replied_at)}</span>}
                                            </p>
                                            <p className="mt-1 whitespace-pre-line">{review.reply_body}</p>
                                        </div>
                                    )}
                                    {isAuthenticated && review.id !== own?.id && (
                                        <button
                                            type="button"
                                            onClick={() => setReportingId(review.id)}
                                            className="mt-3 text-xs text-gray-500 underline hover:text-gray-800"
                                        >
                                            Report this review
                                        </button>
                                    )}
                                </li>
                            ))}
                        </ul>
                    )}
                    {meta && meta.current_page < meta.total_pages && (
                        <Button variant="outline" onClick={loadMore} isLoading={loadingMore} disabled={loadingMore}>Show more reviews</Button>
                    )}
                </div>
            </div>

            {reportingId !== null && (
                <Suspense fallback={null}>
                    <ReportReviewDialog productId={productId} reviewId={reportingId} onClose={() => setReportingId(null)} />
                </Suspense>
            )}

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
