import { useCallback, useEffect, useState } from 'react';
import { CheckCircle } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import Modal from '../../components/ui/Modal';
import { adminAttentionApi, type AnomalyResolution, type PaymentReview, type ReconciliationAnomaly } from '../../api/attention';
import { formatMoney } from '../../lib/money';
import { apiErrorMessage } from '../../utils/apiError';

const formatDate = (iso: string) =>
    new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

/** What the owner has to do about a payment, in words. */
function describeReview(review: PaymentReview): string {
    if (review.duplicate_of_payment_id) return `Duplicate payment: refund ${formatMoney(review.refundable_amount)} to the customer.`;
    if (review.financial_discrepancy) return "The refunds recorded at Razorpay don't match this order's refund records.";
    switch (review.review_reason) {
        case 'late_payment_after_release':
            return 'Paid after the order expired and its stock was released: check stock, then confirm or cancel the order.';
        case 'payment_mismatch':
            return "The payment's amount, currency or order didn't match what Razorpay reported.";
        default:
            return 'This payment needs checking before the order is fulfilled.';
    }
}

const RESOLUTIONS: [AnomalyResolution, string, string][] = [
    ['fixed', 'Fixed', 'I corrected the records or refunded the customer.'],
    ['no_action_needed', 'No action needed', 'I checked it and nothing was wrong.'],
];

/**
 * Money problems the owner has to look at (owner only): payments flagged for review or refund,
 * and reconciliation anomalies, which stay here until the owner marks them resolved. Each is also
 * emailed to the store team when it happens.
 */
export default function AdminAttention() {
    const [reviews, setReviews] = useState<PaymentReview[]>([]);
    const [anomalies, setAnomalies] = useState<ReconciliationAnomaly[]>([]);
    const [loading, setLoading] = useState(true);
    const [resolving, setResolving] = useState<ReconciliationAnomaly | null>(null);
    const [resolution, setResolution] = useState<AnomalyResolution>('fixed');
    const [notes, setNotes] = useState('');
    const [saving, setSaving] = useState(false);

    const load = useCallback(async () => {
        try {
            const [nextReviews, nextAnomalies] = await Promise.all([adminAttentionApi.paymentReviews(), adminAttentionApi.anomalies()]);
            setReviews(nextReviews);
            setAnomalies(nextAnomalies);
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't load what needs attention"));
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    const openResolve = (anomaly: ReconciliationAnomaly) => {
        setResolution('fixed');
        setNotes('');
        setResolving(anomaly);
    };

    const saveResolution = async (event: React.FormEvent) => {
        event.preventDefault();
        if (!resolving || !notes.trim()) return;
        setSaving(true);
        try {
            await adminAttentionApi.resolveAnomaly(resolving.id, resolution, notes.trim());
            toast.success('Marked resolved');
            setResolving(null);
            load();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't mark it resolved"));
        } finally {
            setSaving(false);
        }
    };

    const nothingToDo = !loading && reviews.length === 0 && anomalies.length === 0;

    return (
        <div className="space-y-6">
            <div>
                <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Needs attention</h1>
                <p className="text-sm text-neutral-500 mt-1">Payments and refunds that need you to check them. You were emailed about each one.</p>
            </div>

            {loading ? (
                <p className="text-sm text-neutral-500">Loading…</p>
            ) : nothingToDo ? (
                <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 p-10 text-center">
                    <CheckCircle className="w-10 h-10 mx-auto text-emerald-500" />
                    <p className="mt-3 font-medium text-neutral-800">Nothing needs your attention</p>
                </div>
            ) : (
                <>
                    <section aria-labelledby="payment-reviews-heading" className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
                        <h2 id="payment-reviews-heading" className="px-6 py-4 border-b border-neutral-100 font-semibold text-neutral-900">
                            Payments to review ({reviews.length})
                        </h2>
                        {reviews.length === 0 ? (
                            <p className="px-6 py-4 text-sm text-neutral-500">None.</p>
                        ) : (
                            <ul className="divide-y divide-neutral-100">
                                {reviews.map((review) => (
                                    <li key={review.payment_id} className="px-6 py-4">
                                        <p className="font-medium text-neutral-900">
                                            Order {review.order_number} · {formatMoney(review.amount)}
                                        </p>
                                        <p className="text-sm text-neutral-600 mt-1">{describeReview(review)}</p>
                                        <p className="text-xs text-neutral-400 mt-1">{formatDate(review.created_at)} · open the order under Orders to act on it</p>
                                    </li>
                                ))}
                            </ul>
                        )}
                    </section>

                    <section aria-labelledby="anomalies-heading" className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
                        <h2 id="anomalies-heading" className="px-6 py-4 border-b border-neutral-100 font-semibold text-neutral-900">
                            Refund records that don't match Razorpay ({anomalies.length})
                        </h2>
                        {anomalies.length === 0 ? (
                            <p className="px-6 py-4 text-sm text-neutral-500">None.</p>
                        ) : (
                            <ul className="divide-y divide-neutral-100">
                                {anomalies.map((anomaly) => (
                                    <li key={anomaly.id} className="px-6 py-4 flex flex-col sm:flex-row sm:items-start justify-between gap-3">
                                        <div>
                                            <p className="font-medium text-neutral-900">
                                                {anomaly.orders.length > 0
                                                    ? `Order ${anomaly.orders.map((order) => order.order_number).join(' and ')}`
                                                    : 'No order linked'}
                                            </p>
                                            <p className="text-sm text-neutral-600 mt-1">{anomaly.reason || anomaly.anomaly_type}</p>
                                            <p className="text-xs text-neutral-400 mt-1">
                                                Razorpay refund {anomaly.gateway_refund_id} · {formatDate(anomaly.created_at)}
                                            </p>
                                        </div>
                                        <Button variant="outline" size="sm" onClick={() => openResolve(anomaly)} aria-label={`Mark refund ${anomaly.gateway_refund_id} resolved`}>
                                            Mark resolved
                                        </Button>
                                    </li>
                                ))}
                            </ul>
                        )}
                    </section>
                </>
            )}

            <Modal isOpen={resolving !== null} onClose={() => setResolving(null)} title="Mark resolved" size="md" closeOnBackdrop={!saving} closeOnEscape={!saving}>
                <form onSubmit={saveResolution} className="space-y-4">
                    <fieldset>
                        <legend className="text-sm font-medium text-neutral-700 mb-2">What did you do?</legend>
                        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                            {RESOLUTIONS.map(([value, label, help]) => (
                                <label key={value} className={`rounded-xl border p-3 cursor-pointer ${resolution === value ? 'border-primary-500 bg-primary-50' : 'border-neutral-200'}`}>
                                    <input type="radio" name="anomaly-resolution" value={value} checked={resolution === value} onChange={() => setResolution(value)} className="mr-2" />
                                    <span className="text-sm font-semibold">{label}</span>
                                    <p className="text-xs text-neutral-500 mt-1 ml-5">{help}</p>
                                </label>
                            ))}
                        </div>
                    </fieldset>
                    <div>
                        <label htmlFor="anomaly-notes" className="text-sm font-medium text-neutral-700">Note for the record</label>
                        <textarea id="anomaly-notes" value={notes} onChange={(e) => setNotes(e.target.value)} rows={3} maxLength={2000} required data-autofocus
                            className="mt-1 w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm" />
                    </div>
                    <div className="flex justify-end gap-3">
                        <Button type="button" variant="ghost" onClick={() => setResolving(null)} disabled={saving}>Cancel</Button>
                        <Button type="submit" isLoading={saving} disabled={saving || !notes.trim()}>Mark resolved</Button>
                    </div>
                </form>
            </Modal>
        </div>
    );
}
