import { useState } from 'react';
import { Link, useSearchParams } from 'react-router';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { BadgeCheck, Check, Flag, MessageSquareText, X } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import Modal from '../../components/ui/Modal';
import StarRating from '../../components/reviews/StarRating';
import { reviewsApi, type AdminReview, type ReviewStatus } from '../../api/reviews';
import { ADMIN_REVIEWS_KEY } from '../../hooks/useReviews';
import { REJECTION_REASONS, REPORT_REASONS, type RejectionReason } from '../../lib/reviewRules';
import { getProductRoute } from '../../config/routes.constants';
import { apiErrorMessage } from '../../utils/apiError';

type Tab = ReviewStatus | 'reported';

const TABS: { status: Tab; label: string; empty: string }[] = [
    { status: 'pending', label: 'Waiting', empty: 'Nothing is waiting. New reviews from customers who received a product show up here.' },
    { status: 'approved', label: 'Published', empty: 'No reviews are published yet.' },
    { status: 'reported', label: 'Reported', empty: 'No published review has an open report.' },
    { status: 'rejected', label: 'Rejected', empty: 'No reviews have been rejected. Rejected reviews are deleted after 180 days.' },
];

const formatDate = (iso: string) =>
    new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

/**
 * Reviews (owners and staff): approve or reject what customers write, by the review rules, never
 * because a review is negative. The text is never changed here, and each decision is logged.
 */
export default function AdminReviews() {
    const [searchParams, setSearchParams] = useSearchParams();
    const requested = searchParams.get('status');
    const status: Tab = TABS.some((tab) => tab.status === requested) ? (requested as Tab) : 'pending';
    const [page, setPage] = useState(1);
    const [rejecting, setRejecting] = useState<AdminReview | null>(null);
    const [reason, setReason] = useState<RejectionReason | ''>('');
    const [note, setNote] = useState('');
    const [busyId, setBusyId] = useState<number | null>(null);
    const [replying, setReplying] = useState<AdminReview | null>(null);
    const [replyText, setReplyText] = useState('');
    const queryClient = useQueryClient();

    const { data, isLoading, isError } = useQuery({
        queryKey: [...ADMIN_REVIEWS_KEY, status, page],
        queryFn: () => reviewsApi.adminList(status, page),
    });
    const counts = data ? { ...data.meta.status_counts, reported: data.meta.reported_count } : undefined;
    const tab = TABS.find((candidate) => candidate.status === status)!;

    const chooseTab = (next: Tab) => {
        setPage(1);
        setSearchParams(next === 'pending' ? {} : { status: next }, { replace: true });
    };

    const decide = async (review: AdminReview, decision: ReviewStatus, details: { rejection_reason?: RejectionReason; moderation_note?: string } = {}) => {
        setBusyId(review.id);
        try {
            await reviewsApi.moderate(review.id, decision, details);
            toast.success(decision === 'approved' ? (review.status === 'approved' ? 'Reports closed' : 'Review published') : 'Review rejected');
            setRejecting(null);
            await queryClient.invalidateQueries({ queryKey: ADMIN_REVIEWS_KEY });
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the decision"));
        } finally {
            setBusyId(null);
        }
    };

    const startReplying = (review: AdminReview) => {
        setReplyText(review.reply_body ?? '');
        setReplying(review);
    };

    const saveReply = async (review: AdminReview, text: string) => {
        setBusyId(review.id);
        try {
            await reviewsApi.reply(review.id, text);
            toast.success(text.trim() ? 'Reply saved' : 'Reply removed');
            setReplying(null);
            await queryClient.invalidateQueries({ queryKey: ADMIN_REVIEWS_KEY });
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the reply"));
        } finally {
            setBusyId(null);
        }
    };

    const startRejecting = (review: AdminReview) => {
        setReason('');
        setNote('');
        setRejecting(review);
    };

    return (
        <div className="space-y-6">
            <div>
                <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Reviews</h1>
                <p className="text-sm text-neutral-500 mt-1 max-w-2xl">
                    Only customers who received a product can review it. Publish reviews within a few days. Reject one only if it
                    is spam or fake, abusive, not about the product, shows personal information, or its author asked for it to be removed. Never reject a review for being negative.
                </p>
            </div>

            <div className="flex flex-wrap gap-2" role="tablist" aria-label="Review status">
                {TABS.map(({ status: tabStatus, label }) => (
                    <button
                        key={tabStatus}
                        type="button"
                        role="tab"
                        aria-selected={status === tabStatus}
                        onClick={() => chooseTab(tabStatus)}
                        className={`px-4 py-2 rounded-xl text-sm font-semibold border transition-colors ${status === tabStatus
                            ? 'bg-neutral-900 text-white border-neutral-900'
                            : 'bg-white text-neutral-700 border-neutral-200 hover:bg-neutral-50'}`}
                    >
                        {label}{counts ? ` (${counts[tabStatus]})` : ''}
                    </button>
                ))}
            </div>

            <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
                {isLoading ? (
                    <p className="p-6 text-sm text-neutral-500">Loading…</p>
                ) : isError || !data ? (
                    <p className="p-6 text-sm text-red-600">Couldn't load the reviews. Try again in a moment.</p>
                ) : data.data.length === 0 ? (
                    <div className="p-10 text-center">
                        <MessageSquareText className="w-10 h-10 mx-auto text-neutral-300" />
                        <p className="mt-3 text-sm text-neutral-500 max-w-md mx-auto">{tab.empty}</p>
                    </div>
                ) : (
                    <ul className="divide-y divide-neutral-100">
                        {data.data.map((review) => (
                            <li key={review.id} className="p-5 sm:p-6">
                                <div className="flex flex-wrap items-start justify-between gap-3">
                                    <div className="min-w-0">
                                        {review.product_slug ? (
                                            <Link to={getProductRoute(review.product_slug)} target="_blank" className="text-sm font-semibold text-primary-700 hover:underline">
                                                {review.product_name}
                                            </Link>
                                        ) : (
                                            <span className="text-sm font-semibold text-neutral-800">{review.product_name}</span>
                                        )}
                                        <div className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1">
                                            <StarRating value={review.rating} />
                                            {review.title && <span className="font-semibold text-neutral-900">{review.title}</span>}
                                        </div>
                                    </div>
                                    <div className="flex gap-2">
                                        {review.status === 'approved' && (
                                            <Button size="sm" variant="outline" onClick={() => startReplying(review)} disabled={busyId !== null}>
                                                {review.reply_body ? 'Edit reply' : 'Reply'}
                                            </Button>
                                        )}
                                        {review.status === 'approved' && review.open_reports.length > 0 && (
                                            <Button size="sm" onClick={() => decide(review, 'approved')} isLoading={busyId === review.id} disabled={busyId !== null} leftIcon={<Check className="w-4 h-4" />}>
                                                Keep published
                                            </Button>
                                        )}
                                        {review.status !== 'approved' && (
                                            <Button size="sm" onClick={() => decide(review, 'approved')} isLoading={busyId === review.id} disabled={busyId !== null} leftIcon={<Check className="w-4 h-4" />}>
                                                Publish
                                            </Button>
                                        )}
                                        {review.status !== 'rejected' && (
                                            <Button size="sm" variant="outline" onClick={() => startRejecting(review)} disabled={busyId !== null} leftIcon={<X className="w-4 h-4" />}>
                                                Reject
                                            </Button>
                                        )}
                                    </div>
                                </div>

                                <p className="mt-3 whitespace-pre-line text-sm text-neutral-700">{review.body}</p>

                                <p className="mt-3 text-xs text-neutral-500">
                                    {review.author_name || 'Customer'}{review.author_email ? ` (${review.author_email})` : ''}{review.user_id ? '' : ' · Guest'} · {formatDate(review.created_at)}
                                    {review.edited_at && <span> · Edited {formatDate(review.edited_at)}</span>}
                                    {review.is_verified_purchase && (
                                        <span className="ml-2 inline-flex items-center gap-1 font-semibold text-emerald-700"><BadgeCheck className="w-3.5 h-3.5" /> Verified purchase</span>
                                    )}
                                </p>
                                {review.open_reports.length > 0 && (
                                    <div className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs text-amber-900">
                                        <p className="flex items-center gap-1.5 font-semibold">
                                            <Flag className="w-3.5 h-3.5" /> Reported by {review.open_reports.length} {review.open_reports.length === 1 ? 'shopper' : 'shoppers'}
                                        </p>
                                        <ul className="mt-1 list-disc pl-5">
                                            {review.open_reports.map((report) => (
                                                <li key={`${report.reason}-${report.created_at}`}>
                                                    {REPORT_REASONS[report.reason]}{report.note ? `: ${report.note}` : ''}
                                                </li>
                                            ))}
                                        </ul>
                                        <p className="mt-1">Keep published closes the reports. Reject removes the review.</p>
                                    </div>
                                )}
                                {review.reply_body && (
                                    <p className="mt-3 rounded-lg bg-neutral-50 p-3 text-xs text-neutral-700"><span className="font-semibold">Your reply:</span> {review.reply_body}</p>
                                )}
                                {review.status === 'rejected' && (
                                    <p className="mt-2 text-xs text-red-700">
                                        Rejected: {review.rejection_reason ? REJECTION_REASONS[review.rejection_reason] : 'no reason recorded'}
                                        {review.moderation_note ? ` · Note: ${review.moderation_note}` : ''}
                                    </p>
                                )}
                            </li>
                        ))}
                    </ul>
                )}
            </div>

            {data && data.meta.total_pages > 1 && (
                <div className="flex items-center justify-center gap-4 text-sm">
                    <Button variant="outline" size="sm" onClick={() => setPage(page - 1)} disabled={page <= 1}>Previous</Button>
                    <span className="text-neutral-600">Page {page} of {data.meta.total_pages}</span>
                    <Button variant="outline" size="sm" onClick={() => setPage(page + 1)} disabled={page >= data.meta.total_pages}>Next</Button>
                </div>
            )}

            <Modal isOpen={replying !== null} onClose={() => setReplying(null)} title="Reply to this review" size="md">
                {replying && (
                    <form
                        onSubmit={(e) => {
                            e.preventDefault();
                            saveReply(replying, replyText);
                        }}
                        className="space-y-4"
                    >
                        <p className="text-sm text-neutral-600">Everyone sees this under the review, with your store's name. Keep it polite, and leave it empty to remove your reply.</p>
                        <div className="space-y-1.5">
                            <label htmlFor="review-reply" className="block text-sm font-medium text-neutral-700">Your reply</label>
                            <textarea
                                id="review-reply"
                                value={replyText}
                                onChange={(e) => setReplyText(e.target.value)}
                                maxLength={1000}
                                rows={4}
                                className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
                            />
                        </div>
                        <div className="flex justify-end gap-3 pt-2 border-t border-neutral-100">
                            <Button type="button" variant="outline" onClick={() => setReplying(null)} disabled={busyId !== null}>Cancel</Button>
                            <Button type="submit" disabled={busyId !== null} isLoading={busyId === replying.id}>Save reply</Button>
                        </div>
                    </form>
                )}
            </Modal>

            <Modal isOpen={rejecting !== null} onClose={() => setRejecting(null)} title="Reject this review?" size="md">
                {rejecting && (
                    <form
                        onSubmit={(e) => {
                            e.preventDefault();
                            if (reason) decide(rejecting, 'rejected', { rejection_reason: reason, moderation_note: note.trim() || undefined });
                        }}
                        className="space-y-4"
                    >
                        <p className="text-sm text-neutral-600">
                            The customer sees the reason. Reject only for breaking the review rules or when the author asked for the review to be removed, never for being negative.
                        </p>
                        <fieldset className="space-y-2">
                            <legend className="text-sm font-semibold text-neutral-800 mb-1">Why?</legend>
                            {(Object.keys(REJECTION_REASONS) as RejectionReason[]).map((value) => (
                                <label key={value} className="flex items-start gap-2 text-sm text-neutral-800">
                                    <input type="radio" name="rejection-reason" value={value} checked={reason === value} onChange={() => setReason(value)} className="mt-1" />
                                    {REJECTION_REASONS[value]}
                                </label>
                            ))}
                        </fieldset>
                        <div className="space-y-1.5">
                            <label htmlFor="rejection-note" className="block text-sm font-medium text-neutral-700">Note for your team (optional)</label>
                            <textarea
                                id="rejection-note"
                                value={note}
                                onChange={(e) => setNote(e.target.value)}
                                rows={2}
                                className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
                                placeholder="Only your team sees this"
                            />
                        </div>
                        <div className="flex justify-end gap-3 pt-2 border-t border-neutral-100">
                            <Button type="button" variant="outline" onClick={() => setRejecting(null)} disabled={busyId !== null}>Cancel</Button>
                            <Button type="submit" variant="danger" disabled={!reason || busyId !== null} isLoading={busyId === rejecting.id}>Reject review</Button>
                        </div>
                    </form>
                )}
            </Modal>
        </div>
    );
}
