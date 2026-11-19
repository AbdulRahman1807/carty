import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { Undo2 } from 'lucide-react';
import Button from '../ui/Button';
import { useAuth } from '../../contexts/AuthContext';
import { RETURN_STATUS_LABELS, ReturnsAPI, type OrderReturn } from '../../api/returns';
import { formatMoney, paiseToDecimal, toPaise, type Money } from '../../lib/money';
import { MANUAL_REFUND_METHODS, type ManualRefundMethod } from '../../api/order';

const money = (value: Money) => formatMoney(value, { showPaise: true });
// The refund field accepts rupees with at most two decimals.
const REFUND_INPUT = /^\d+(\.\d{1,2})?$/;
const when = (iso?: string | null) =>
    iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';

const STATUS_STYLE: Record<OrderReturn['status'], string> = {
    requested: 'bg-amber-100 text-amber-800',
    approved: 'bg-blue-100 text-blue-800',
    rejected: 'bg-red-100 text-red-700',
    completed: 'bg-green-100 text-green-700',
};

type Step =
    | { kind: 'approve' }
    | { kind: 'reject' }
    | { kind: 'receive'; refund: string; restock: boolean; refundMethod: ManualRefundMethod | ''; refundReference: string };

/**
 * The store team's side of returns, inside an order: review a request (approve, which emails the
 * customer the return address, or decline with a reason), then mark the items received, which
 * restocks them and refunds the customer. Staff can refund up to the returned items' value; only
 * the owner can refund more (the API enforces both).
 *
 * paidInCash: the order was paid in cash on delivery, so Razorpay can't refund it. The team pays
 * the customer back itself and records how (UPI, bank transfer or cash) and the reference.
 */
export default function OrderReturnsPanel({ returns, onChanged, paidInCash = false }: { returns: OrderReturn[]; onChanged: () => void; paidInCash?: boolean }) {
    const { isOwner } = useAuth();
    const [openId, setOpenId] = useState<number | null>(null);
    const [step, setStep] = useState<Step | null>(null);
    const [note, setNote] = useState('');
    const [busy, setBusy] = useState(false);

    if (returns.length === 0) return null;
    const newestFirst = [...returns].sort((a, b) => b.requested_at.localeCompare(a.requested_at));

    const start = (ret: OrderReturn, next: Step) => {
        setOpenId(ret.id);
        setStep(next);
        setNote('');
    };
    const close = () => {
        setOpenId(null);
        setStep(null);
        setNote('');
    };

    const run = async (ret: OrderReturn) => {
        if (!step) return;
        setBusy(true);
        try {
            if (step.kind === 'approve') {
                await ReturnsAPI.approve(ret.id, note.trim() || undefined);
                toast.success('Return approved. The customer has been emailed the return address.');
            } else if (step.kind === 'reject') {
                await ReturnsAPI.reject(ret.id, note.trim());
                toast.success('Return declined. The customer has been emailed the reason.');
            } else {
                await ReturnsAPI.receive(ret.id, {
                    restock: step.restock,
                    refund_amount: paiseToDecimal(toPaise(step.refund)),
                    notes: note.trim() || undefined,
                    ...(paidInCash ? { refund_method: step.refundMethod || undefined, refund_reference: step.refundReference.trim() || undefined } : {}),
                });
                toast.success(paidInCash ? 'Return received and your refund recorded.' : 'Return received. The refund has been started.');
            }
            close();
            onChanged();
        } catch (err: unknown) {
            toast.error((err as { message?: string })?.message || 'That didn’t work. Please try again.');
        } finally {
            setBusy(false);
        }
    };

    const refundInvalid = (ret: OrderReturn) => {
        if (step?.kind !== 'receive') return false;
        const refund = step.refund.trim();
        if (!REFUND_INPUT.test(refund)) return true;
        return !isOwner && toPaise(refund) > toPaise(ret.refund_amount);
    };
    // A cash-paid refund needs to say how the customer was paid back.
    const refundMethodMissing = () => paidInCash && step?.kind === 'receive' && toPaise(step.refund) > 0 && !step.refundMethod;

    return (
        <div className="space-y-4">
            <h3 className="text-sm font-semibold text-neutral-900 flex items-center gap-2">
                <Undo2 className="w-4 h-4 text-neutral-600" />
                Returns ({returns.length})
            </h3>
            <div className="border border-neutral-100 rounded-2xl overflow-hidden divide-y divide-neutral-100">
                {newestFirst.map((ret) => (
                    <div key={ret.id} className="p-4 bg-white space-y-3">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                            <div className="flex items-center gap-2 flex-wrap">
                                <span className="font-bold text-sm text-neutral-900">{ret.reason}</span>
                                <span className={`px-2 py-0.5 rounded-full text-xs font-medium ${STATUS_STYLE[ret.status]}`}>
                                    {RETURN_STATUS_LABELS[ret.status]}
                                </span>
                            </div>
                            <span className="text-xs text-neutral-500">Requested {when(ret.requested_at)}</span>
                        </div>

                        <ul className="text-sm text-neutral-700 space-y-0.5">
                            {ret.return_items.map((item) => (
                                <li key={item.id}>
                                    {item.quantity} × {item.product_name}
                                    <span className="text-neutral-400"> · {money(item.price)} each</span>
                                </li>
                            ))}
                        </ul>

                        {ret.customer_note && (
                            <p className="text-sm text-neutral-700 bg-neutral-50 rounded-lg px-3 py-2">
                                <span className="font-semibold">Customer:</span> {ret.customer_note}
                            </p>
                        )}
                        {ret.admin_notes && (
                            <p className="text-xs text-neutral-600"><span className="font-semibold">Team note:</span> {ret.admin_notes}</p>
                        )}
                        <p className="text-xs text-neutral-500">
                            {ret.status === 'completed' ? 'Refunded' : 'Refund on receipt'}: <span className="font-semibold text-neutral-800">{money(ret.refund_amount)}</span>
                        </p>

                        {openId === ret.id && step ? (
                            <div className="rounded-xl border border-neutral-200 bg-neutral-50 p-3 space-y-3">
                                {step.kind === 'receive' && (
                                    <div className="flex flex-wrap items-end gap-4">
                                        <label className="text-sm">
                                            <span className="block text-xs font-semibold text-neutral-700 mb-1">Refund amount (₹)</span>
                                            <input
                                                type="number"
                                                min={0}
                                                step="0.01"
                                                value={step.refund}
                                                onChange={(e) => setStep({ ...step, refund: e.target.value })}
                                                className="w-36 rounded-lg border border-neutral-300 text-sm py-1.5 px-2"
                                            />
                                        </label>
                                        <label className="flex items-center gap-2 text-sm text-neutral-700 pb-1.5">
                                            <input
                                                type="checkbox"
                                                checked={step.restock}
                                                onChange={(e) => setStep({ ...step, restock: e.target.checked })}
                                                className="h-4 w-4 rounded border-neutral-300"
                                            />
                                            Put the items back in stock
                                        </label>
                                    </div>
                                )}
                                {step.kind === 'receive' && paidInCash && (
                                    <div className="space-y-2">
                                        <p className="text-xs text-neutral-600">
                                            This order was paid in cash on delivery, so it can't be refunded online. Pay the customer back
                                            yourself, then record how.
                                        </p>
                                        <div className="flex flex-wrap items-end gap-4">
                                            <label className="text-sm">
                                                <span className="block text-xs font-semibold text-neutral-700 mb-1">Refunded by</span>
                                                <select
                                                    value={step.refundMethod}
                                                    onChange={(e) => setStep({ ...step, refundMethod: e.target.value as ManualRefundMethod | '' })}
                                                    className="w-40 rounded-lg border border-neutral-300 text-sm py-1.5 px-2 bg-white"
                                                >
                                                    <option value="">Choose</option>
                                                    {MANUAL_REFUND_METHODS.map((m) => (
                                                        <option key={m.value} value={m.value}>{m.label}</option>
                                                    ))}
                                                </select>
                                            </label>
                                            <label className="text-sm flex-1 min-w-[12rem]">
                                                <span className="block text-xs font-semibold text-neutral-700 mb-1">Reference (UPI or bank transfer, optional)</span>
                                                <input
                                                    maxLength={100}
                                                    value={step.refundReference}
                                                    onChange={(e) => setStep({ ...step, refundReference: e.target.value })}
                                                    className="w-full rounded-lg border border-neutral-300 text-sm py-1.5 px-2"
                                                />
                                            </label>
                                        </div>
                                    </div>
                                )}
                                {refundInvalid(ret) && (
                                    <p className="text-xs text-red-600">
                                        {isOwner ? 'Enter a valid amount.' : `Staff can refund up to ${money(ret.refund_amount)}; ask the owner for more.`}
                                    </p>
                                )}
                                <label className="block text-sm">
                                    <span className="block text-xs font-semibold text-neutral-700 mb-1">
                                        {step.kind === 'reject' ? 'Reason (emailed to the customer)' : 'Note (optional, for the team)'}
                                    </span>
                                    <textarea
                                        rows={2}
                                        maxLength={1000}
                                        value={note}
                                        onChange={(e) => setNote(e.target.value)}
                                        className="w-full rounded-lg border border-neutral-300 text-sm py-1.5 px-2"
                                    />
                                </label>
                                <div className="flex justify-end gap-2">
                                    <Button size="sm" variant="outline" onClick={close} disabled={busy}>Back</Button>
                                    <Button
                                        size="sm"
                                        variant={step.kind === 'reject' ? 'danger' : 'primary'}
                                        onClick={() => run(ret)}
                                        isLoading={busy}
                                        disabled={(step.kind === 'reject' && note.trim() === '') || refundInvalid(ret) || refundMethodMissing()}
                                    >
                                        {step.kind === 'approve' ? 'Approve return' : step.kind === 'reject' ? 'Decline return' : paidInCash ? 'Mark received and record refund' : 'Mark received and refund'}
                                    </Button>
                                </div>
                            </div>
                        ) : (
                            <div className="flex flex-wrap gap-2">
                                {ret.status === 'requested' && (
                                    <>
                                        <Button size="sm" onClick={() => start(ret, { kind: 'approve' })}>Approve</Button>
                                        <Button size="sm" variant="outline" onClick={() => start(ret, { kind: 'reject' })}>Decline</Button>
                                    </>
                                )}
                                {ret.status === 'approved' && (
                                    <Button
                                        size="sm"
                                        onClick={() => start(ret, { kind: 'receive', refund: paiseToDecimal(toPaise(ret.refund_amount)), restock: true, refundMethod: '', refundReference: '' })}
                                    >
                                        Items received
                                    </Button>
                                )}
                            </div>
                        )}
                    </div>
                ))}
            </div>
        </div>
    );
}
