import { Undo2 } from 'lucide-react';
import { RETURN_STATUS_LABELS, type OrderReturn } from '../../api/returns';
import { formatMoney, type Money } from '../../lib/money';

/** What happens next, per status, in the customer's words. */
const NEXT_STEP: Partial<Record<OrderReturn['status'], string>> = {
    requested: 'The store is reviewing your request. We’ll email you when it’s decided.',
    approved: 'Approved. Please send the items to the return address in the email we sent you. Your refund is issued once they arrive.',
    rejected: 'The store declined this return. We’ve emailed you the reason.',
    completed: 'The items are back and your refund has been issued. It can take 5–7 working days to reach your account.',
};

const STATUS_STYLE: Record<OrderReturn['status'], string> = {
    requested: 'bg-amber-50 text-amber-700 border-amber-200',
    approved: 'bg-blue-50 text-blue-700 border-blue-200',
    rejected: 'bg-red-50 text-red-700 border-red-200',
    received: 'bg-blue-50 text-blue-700 border-blue-200',
    completed: 'bg-emerald-50 text-emerald-700 border-emerald-200',
    cancelled: 'bg-neutral-50 text-neutral-600 border-neutral-200',
};

const money = (value: Money) => formatMoney(value);

/** The customer's return requests for one order, newest first, inside the order card. */
export default function OrderReturnSummary({ returns }: { returns: OrderReturn[] }) {
    if (returns.length === 0) return null;
    const newestFirst = [...returns].sort((a, b) => b.requested_at.localeCompare(a.requested_at));

    return (
        <div>
            <p className="text-xs font-bold uppercase tracking-widest text-neutral-400 mb-3 px-1">Returns</p>
            <div className="space-y-2.5">
                {newestFirst.map((ret) => (
                    <div key={ret.id} className="rounded-2xl border border-neutral-100 bg-white px-5 py-4 text-sm">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                            <span className="flex items-center gap-2 font-bold text-neutral-900">
                                <Undo2 className="w-4 h-4 text-neutral-500" aria-hidden="true" />
                                {ret.reason}
                            </span>
                            <span className={`inline-flex items-center px-2.5 py-0.5 text-xs font-bold rounded-lg border ${STATUS_STYLE[ret.status]}`}>
                                {RETURN_STATUS_LABELS[ret.status]}
                            </span>
                        </div>
                        <ul className="mt-2 text-xs text-neutral-600 space-y-0.5">
                            {ret.return_items.map((item) => (
                                <li key={item.id}>{item.quantity} × {item.product_name}</li>
                            ))}
                        </ul>
                        {ret.customer_note && <p className="mt-2 text-xs text-neutral-500 italic">“{ret.customer_note}”</p>}
                        <p className="mt-2 text-xs text-neutral-500">
                            Requested {new Date(ret.requested_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}
                            {' · '}
                            {ret.status === 'completed' ? 'Refunded' : 'Estimated refund'} {money(ret.refund_amount)}
                        </p>
                        {NEXT_STEP[ret.status] && <p className="mt-2 text-xs text-neutral-700">{NEXT_STEP[ret.status]}</p>}
                    </div>
                ))}
            </div>
        </div>
    );
}
