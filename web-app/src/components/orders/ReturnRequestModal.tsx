import { useMemo, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import Modal from '../ui/Modal';
import Button from '../ui/Button';
import { ReturnsAPI, type ReturnOptions } from '../../api/returns';
import { useStorefront } from '../../contexts/useStorefront';

const NOTE_LIMIT = 1000;

interface ReturnRequestModalProps {
    isOpen: boolean;
    onClose: () => void;
    /** Called after the request is accepted, to reload the orders. */
    onRequested: () => void;
    order: {
        id: number;
        order_number: string;
        order_items: { id: number; product_name: string; variant_name?: string | null; quantity: number; price: number | string }[];
        return_options: ReturnOptions;
    };
    /** A guest's order is returned with its guest token (from the receipt). */
    guestToken?: string;
}

const formatDate = (iso: string) => new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'long', year: 'numeric' });

/**
 * The customer's return request for a delivered order: which items (and how many), why, and any
 * details. The store reviews it; the customer is emailed when it is approved (with the return
 * address) or declined, and refunded when the items are back.
 */
export default function ReturnRequestModal({ isOpen, onClose, onRequested, order, guestToken }: ReturnRequestModalProps) {
    const returnable = useMemo(
        () => new Map(order.return_options.items.map((item) => [item.order_item_id, item.returnable_quantity])),
        [order.return_options.items],
    );
    const { return_reasons: reasons } = useStorefront().config.wording;
    const items = order.order_items.filter((item) => (returnable.get(item.id) ?? 0) > 0);

    // Everything is selected at its full returnable quantity to start with: the common case.
    const [quantities, setQuantities] = useState<Record<number, number>>(
        () => Object.fromEntries(items.map((item) => [item.id, returnable.get(item.id) ?? 0])),
    );
    const [reason, setReason] = useState('');
    const [note, setNote] = useState('');
    const [submitting, setSubmitting] = useState(false);
    const [error, setError] = useState<string | null>(null);

    const selected = Object.entries(quantities).filter(([, qty]) => qty > 0);
    const canSubmit = selected.length > 0 && reason !== '' && !submitting;

    const setQuantity = (itemId: number, qty: number) => setQuantities((prev) => ({ ...prev, [itemId]: qty }));

    const submit = async () => {
        if (!canSubmit) return;
        setSubmitting(true);
        setError(null);
        try {
            await ReturnsAPI.request(order.id, {
                reason,
                notes: note.trim() || undefined,
                items: selected.map(([id, quantity]) => ({ order_item_id: Number(id), quantity })),
            }, guestToken);
            toast.success('Return requested. We’ll email you once the store has reviewed it.');
            onRequested();
            onClose();
        } catch (err: unknown) {
            setError((err as { message?: string })?.message || 'We couldn’t send your return request. Please try again.');
        } finally {
            setSubmitting(false);
        }
    };

    return (
        <Modal
            isOpen={isOpen}
            onClose={onClose}
            title={`Return items from order #${order.order_number}`}
            description={order.return_options.deadline ? `You can request a return until ${formatDate(order.return_options.deadline)}.` : undefined}
            size="md"
            footer={(
                <div className="flex justify-end gap-3">
                    <Button variant="outline" onClick={onClose} disabled={submitting}>Cancel</Button>
                    <Button onClick={submit} disabled={!canSubmit} isLoading={submitting}>Request return</Button>
                </div>
            )}
        >
            <div className="space-y-6">
                <fieldset>
                    <legend className="text-sm font-semibold text-neutral-900 mb-3">Items to return</legend>
                    <ul className="divide-y divide-neutral-100 border border-neutral-200 rounded-xl">
                        {items.map((item) => {
                            const max = returnable.get(item.id) ?? 0;
                            const qty = quantities[item.id] ?? 0;
                            return (
                                <li key={item.id} className="flex items-center gap-3 p-3">
                                    <input
                                        id={`return-item-${item.id}`}
                                        type="checkbox"
                                        className="h-4 w-4 rounded border-neutral-300 text-primary-600 focus:ring-primary-500"
                                        checked={qty > 0}
                                        onChange={(e) => setQuantity(item.id, e.target.checked ? max : 0)}
                                    />
                                    <label htmlFor={`return-item-${item.id}`} className="flex-1 min-w-0 text-sm">
                                        <span className="font-medium text-neutral-900 block truncate">{item.product_name}</span>
                                        {item.variant_name && <span className="text-neutral-500">{item.variant_name}</span>}
                                    </label>
                                    {max > 1 && (
                                        <select
                                            aria-label={`Quantity of ${item.product_name} to return`}
                                            className="rounded-lg border border-neutral-300 text-sm py-1.5 pl-2 pr-7 focus:ring-primary-500 focus:border-primary-500"
                                            value={qty}
                                            onChange={(e) => setQuantity(item.id, Number(e.target.value))}
                                        >
                                            {Array.from({ length: max + 1 }, (_, n) => (
                                                <option key={n} value={n}>{n}</option>
                                            ))}
                                        </select>
                                    )}
                                </li>
                            );
                        })}
                    </ul>
                </fieldset>

                <div>
                    <label htmlFor="return-reason" className="block text-sm font-semibold text-neutral-900 mb-2">Reason</label>
                    <select
                        id="return-reason"
                        required
                        className="w-full rounded-xl border border-neutral-300 text-sm py-2.5 px-3 focus:ring-primary-500 focus:border-primary-500"
                        value={reason}
                        onChange={(e) => setReason(e.target.value)}
                    >
                        <option value="" disabled>Choose a reason</option>
                        {reasons.map((label) => <option key={label} value={label}>{label}</option>)}
                    </select>
                </div>

                <div>
                    <label htmlFor="return-note" className="block text-sm font-semibold text-neutral-900 mb-2">
                        Details <span className="font-normal text-neutral-500">(optional)</span>
                    </label>
                    <textarea
                        id="return-note"
                        rows={3}
                        maxLength={NOTE_LIMIT}
                        className="w-full rounded-xl border border-neutral-300 text-sm py-2.5 px-3 focus:ring-primary-500 focus:border-primary-500"
                        placeholder="Anything that helps the store, e.g. what was damaged."
                        value={note}
                        onChange={(e) => setNote(e.target.value)}
                    />
                    <p className="mt-1 text-xs text-neutral-500 text-right">{note.length}/{NOTE_LIMIT}</p>
                </div>

                <p className="text-xs text-neutral-500">
                    The store will review your request and email you. If it’s approved, you’ll get the return address; your refund is issued
                    once the items are back.
                </p>

                {error && <p className="text-sm text-red-600" role="alert">{error}</p>}
            </div>
        </Modal>
    );
}
