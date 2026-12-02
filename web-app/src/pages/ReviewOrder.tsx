import { useCallback, useEffect, useState } from 'react';
import { Link, useParams } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import { ROUTES, getProductRoute } from '../config/routes.constants';
import { orderReviewsApi, type OrderReviewItem, type OrderReviewPage } from '../api/orderReviews';
import { REVIEW_RULES } from '../lib/reviewRules';
import { apiErrorMessage } from '../utils/apiError';
import { firstImage } from '../utils/images';
import Button from '../components/ui/Button';
import ConfirmDialog from '../components/ui/ConfirmDialog';
import ResponsiveImage from '../components/ui/ResponsiveImage';
import OwnReview from '../components/reviews/OwnReview';
import ReviewForm from '../components/reviews/ReviewForm';

const formatDate = (iso: string) => new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

interface ItemProps {
    item: OrderReviewItem;
    token: string;
    /** Reload the page's data (after a review is deleted, so the product can be reviewed again). */
    onReload: () => void;
}

function ReviewItem({ item, token, onReload }: ItemProps) {
    const [review, setReview] = useState(item.review);
    const [writing, setWriting] = useState(false);
    const [confirmingDelete, setConfirmingDelete] = useState(false);
    const [deleting, setDeleting] = useState(false);
    const image = firstImage([item.image]);

    const remove = async () => {
        if (!review) return;
        setDeleting(true);
        try {
            await orderReviewsApi.remove(token, review.id);
            toast.success('Your review was deleted');
            setConfirmingDelete(false);
            setReview(null);
            onReload();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't delete your review"));
        } finally {
            setDeleting(false);
        }
    };

    return (
        <li className="rounded-2xl border border-gray-200 bg-white p-5 sm:p-6">
            <div className="flex items-center gap-4">
                <div className="h-16 w-16 shrink-0 overflow-hidden rounded-xl bg-gray-50">
                    <ResponsiveImage image={image} alt={item.name} sizes="64px" className="h-full w-full object-cover" />
                </div>
                <Link to={getProductRoute(item.slug)} className="text-base font-semibold text-gray-900 hover:text-indigo-600">{item.name}</Link>
            </div>

            <div className="mt-4">
                {writing ? (
                    <ReviewForm
                        review={review}
                        submit={(input) => (review ? orderReviewsApi.update(token, review.id, input) : orderReviewsApi.create(token, item.product_id, input))}
                        onCancel={() => setWriting(false)}
                        onSaved={(saved) => {
                            setReview(saved);
                            setWriting(false);
                        }}
                    />
                ) : review ? (
                    <OwnReview review={review} onEdit={() => setWriting(true)} onDelete={() => setConfirmingDelete(true)} />
                ) : item.can_review ? (
                    <Button onClick={() => setWriting(true)}>Write a review</Button>
                ) : (
                    <p className="text-sm text-gray-600">{item.message}</p>
                )}
            </div>

            <ConfirmDialog
                isOpen={confirmingDelete}
                onClose={() => setConfirmingDelete(false)}
                onConfirm={remove}
                isLoading={deleting}
                variant="danger"
                title="Delete your review?"
                message="It will be removed, and you can write a new one."
                confirmText="Delete"
            />
        </li>
    );
}

/**
 * Review what was delivered, from the link in the review request email. No sign-in: the link
 * names the order, so guests can review too.
 */
export default function ReviewOrder() {
    const { token = '' } = useParams<{ token: string }>();
    const [page, setPage] = useState<OrderReviewPage | null>(null);
    const [problem, setProblem] = useState<string | null>(null);
    const [loading, setLoading] = useState(true);

    const load = useCallback(async () => {
        try {
            setPage(await orderReviewsApi.get(token));
            setProblem(null);
        } catch (err: unknown) {
            setProblem(apiErrorMessage(err, "We couldn't open this review link."));
        } finally {
            setLoading(false);
        }
    }, [token]);

    useEffect(() => {
        load();
    }, [load]);

    return (
        <div className="min-h-[70vh] bg-neutral-50 px-4 py-12">
            <div className="mx-auto max-w-2xl">
                {loading ? (
                    <p className="text-center text-gray-500">Loading…</p>
                ) : problem || !page ? (
                    <div role="alert" className="rounded-2xl border border-gray-200 bg-white p-8 text-center">
                        <h1 className="text-xl font-bold text-gray-900 mb-2">We couldn't open this link</h1>
                        <p className="text-sm text-gray-600 mb-6">{problem}</p>
                        <Link to={ROUTES.HOME} className="font-semibold text-indigo-600 hover:underline">Back to the store</Link>
                    </div>
                ) : (
                    <>
                        <div className="mb-8 text-center">
                            <h1 className="text-3xl font-bold text-gray-900 tracking-tight mb-2">How was your order?</h1>
                            <p className="text-gray-600">
                                Order {page.order_number}{page.delivered_at ? `, delivered ${formatDate(page.delivered_at)}` : ''}. Tell other shoppers what you thought.
                            </p>
                        </div>
                        <ul className="space-y-5">
                            {page.items.map((item) => <ReviewItem key={item.product_id} item={item} token={token} onReload={load} />)}
                        </ul>
                        <details className="mt-8 rounded-xl border border-gray-200 bg-white p-4 text-sm text-gray-600">
                            <summary className="cursor-pointer font-semibold text-gray-800">How reviews work</summary>
                            <ul className="mt-3 list-disc space-y-1.5 pl-5">
                                {REVIEW_RULES.map((rule) => <li key={rule}>{rule}</li>)}
                            </ul>
                        </details>
                    </>
                )}
            </div>
        </div>
    );
}
