import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { reviewsApi } from '../../api/reviews';
import { REPORT_REASONS, type ReportReason } from '../../lib/reviewRules';
import { apiErrorMessage } from '../../utils/apiError';
import Button from '../ui/Button';
import Modal from '../ui/Modal';

interface ReportReviewDialogProps {
    productId: number | string;
    reviewId: number | null;
    onClose: () => void;
}

/** Why a shopper is reporting a published review. The team decides; the review stays up meanwhile. */
export default function ReportReviewDialog({ productId, reviewId, onClose }: ReportReviewDialogProps) {
    const [reason, setReason] = useState<ReportReason | ''>('');
    const [note, setNote] = useState('');
    const [sending, setSending] = useState(false);

    const send = async (e: React.FormEvent) => {
        e.preventDefault();
        if (!reason || reviewId === null) return;
        setSending(true);
        try {
            await reviewsApi.report(productId, reviewId, { reason, note: note.trim() || undefined });
            toast.success('Thanks. The team will look at this review.');
            onClose();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't send your report"));
        } finally {
            setSending(false);
        }
    };

    return (
        <Modal isOpen={reviewId !== null} onClose={onClose} title="Report this review" size="md">
            <form onSubmit={send} className="space-y-4">
                <p className="text-sm text-gray-600">
                    Tell us how it breaks the review rules. We check it and decide. It isn't hidden meanwhile, and we never remove a review for being negative.
                </p>
                <fieldset className="space-y-2">
                    <legend className="mb-1 text-sm font-semibold text-gray-800">What's wrong with it?</legend>
                    {(Object.keys(REPORT_REASONS) as ReportReason[]).map((value) => (
                        <label key={value} className="flex items-start gap-2 text-sm text-gray-800">
                            <input type="radio" name="report-reason" value={value} checked={reason === value} onChange={() => setReason(value)} className="mt-1" />
                            {REPORT_REASONS[value]}
                        </label>
                    ))}
                </fieldset>
                <div className="space-y-1.5">
                    <label htmlFor="report-note" className="block text-sm font-medium text-gray-700">More detail (optional)</label>
                    <textarea
                        id="report-note"
                        value={note}
                        onChange={(e) => setNote(e.target.value)}
                        maxLength={500}
                        rows={3}
                        className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                    />
                </div>
                <div className="flex justify-end gap-3 border-t border-gray-100 pt-2">
                    <Button type="button" variant="outline" onClick={onClose} disabled={sending}>Cancel</Button>
                    <Button type="submit" disabled={!reason || sending} isLoading={sending}>Send report</Button>
                </div>
            </form>
        </Modal>
    );
}
