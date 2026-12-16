import { useState } from "react";
import { AlertTriangle, ArrowDownCircle, RefreshCw, ShieldAlert, XCircle } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import { MANUAL_REFUND_METHODS, type Payment, type RefundOperation } from "../../../api/order";
import { AdminRefundAPI } from "../../../api/adminRefund";
import { useAuth } from "../../../contexts/useAuth";
import { formatMoney, formatPaise } from "../../../lib/money";
import { apiErrorMessage } from "../../../utils/apiError";
import Button from "../../ui/Button";
import ConfirmDialog from "../../ui/ConfirmDialog";
import { canMarkFailed, refundableOf } from "../../../lib/adminOrder";
import PaymentRefundDialog from "./PaymentRefundDialog";

/**
 * The order's refunds, with a Reconcile button for the owner on each gateway refund, and Mark
 * failed on one Razorpay never confirmed. The owner can also refund a payment that still has
 * money in it (`refundablePayments`): a duplicate payment, or part of what the customer paid.
 */
export default function RefundLedger({ refundOperations, refundablePayments = [], onChanged }: {
    refundOperations: RefundOperation[];
    refundablePayments?: Payment[];
    onChanged?: () => void;
}) {
    const [refunding, setRefunding] = useState<Payment | null>(null);
    const [reconcilingId, setReconcilingId] = useState<number | null>(null);
    const [failing, setFailing] = useState<RefundOperation | null>(null);
    const [markingFailed, setMarkingFailed] = useState(false);
    // Reconciling refunds is the owner's.
    const { isOwner } = useAuth();

    const handleReconcile = async (refundId: number) => {
        setReconcilingId(refundId);
        try {
            const response = await AdminRefundAPI.reconcile(refundId);
            toast.info(response.message || `Reconciliation queued for refund #${refundId} (HTTP 202 Accepted)`);
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Failed to initiate reconciliation"));
        } finally {
            setReconcilingId(null);
        }
    };

    const handleMarkFailed = async () => {
        if (!failing) return;
        setMarkingFailed(true);
        try {
            await AdminRefundAPI.markFailed(failing.id);
            toast.success("Refund marked failed. Its amount can be refunded again.");
            setFailing(null);
            onChanged?.();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't mark the refund failed"));
        } finally {
            setMarkingFailed(false);
        }
    };

    return (
        <div className="space-y-4">
            <ConfirmDialog
                isOpen={failing !== null}
                onClose={() => setFailing(null)}
                onConfirm={handleMarkFailed}
                isLoading={markingFailed}
                title="Mark this refund failed?"
                message={`Only do this after checking your Razorpay dashboard: the refund of ${failing ? formatMoney(failing.amount, { showPaise: true }) : ""} must not be there. The store checks Razorpay again first. The customer is not refunded; refund the order again afterwards.`}
                confirmText="Mark failed"
            />
            {refunding && <PaymentRefundDialog payment={refunding} onClose={() => setRefunding(null)} onRefunded={() => onChanged?.()} />}
            <div className="flex items-center justify-between">
                <h3 className="text-sm font-semibold text-neutral-900 flex items-center gap-2">
                    <ArrowDownCircle className="w-4 h-4 text-neutral-600" />
                    Refund History & Reconciliation ({refundOperations.length})
                </h3>
            </div>

            {refundOperations.length === 0 ? (
                <div className="p-4 rounded-xl border border-dashed border-neutral-200 text-center text-xs text-neutral-500">
                    No refund operations recorded for this order.
                </div>
            ) : (
                <div className="border border-neutral-100 rounded-2xl overflow-hidden divide-y divide-neutral-100">
                    {refundOperations.map((refund) => (
                        <div key={refund.id} className="p-4 bg-white flex flex-col sm:flex-row sm:items-center justify-between gap-3 hover:bg-neutral-50/50 transition-colors">
                            <div className="space-y-1">
                                <div className="flex items-center gap-2 flex-wrap">
                                    <span className="font-bold text-sm text-neutral-900">
                                        {formatMoney(refund.amount, { showPaise: true })}
                                    </span>
                                    <span className={`px-2 py-0.5 rounded-full text-xs font-medium uppercase tracking-wider ${
                                        refund.status === "processed"
                                            ? "bg-green-100 text-green-700"
                                            : refund.status === "failed"
                                            ? "bg-red-100 text-red-700"
                                            : refund.status === "reconciliation_needed"
                                            ? "bg-orange-100 text-orange-700"
                                            : refund.status === "rate_limited"
                                            ? "bg-purple-100 text-purple-700"
                                            : "bg-amber-100 text-amber-700"
                                    }`}>
                                        {refund.status.replace("_", " ")}
                                    </span>
                                    {refund.financial_discrepancy && (
                                        <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-red-100 text-red-700 border border-red-200">
                                            <ShieldAlert className="w-3 h-3" />
                                            Discrepancy: {formatMoney(refund.discrepancy_amount, { showPaise: true })}
                                        </span>
                                    )}
                                    {refund.requires_manual_review && (
                                        <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-amber-100 text-amber-800 border border-amber-200">
                                            <AlertTriangle className="w-3 h-3" />
                                            Manual Review
                                        </span>
                                    )}
                                </div>
                                <div className="flex items-center gap-4 text-xs text-neutral-500 flex-wrap">
                                    <span>ID: #{refund.id}</span>
                                    {refund.gateway_refund_id && (
                                        <span className="font-mono">Gateway: {refund.gateway_refund_id}</span>
                                    )}
                                    {refund.refund_method && refund.refund_method !== "razorpay" && (
                                        <span>
                                            Paid by the store: {MANUAL_REFUND_METHODS.find((m) => m.value === refund.refund_method)?.label ?? refund.refund_method}
                                            {refund.external_reference ? <span className="font-mono"> · Ref {refund.external_reference}</span> : null}
                                        </span>
                                    )}
                                    {refund.created_at && (
                                        <span>{new Date(refund.created_at).toLocaleString()}</span>
                                    )}
                                </div>
                                {refund.manual_review_reason && (
                                    <p className="text-xs text-amber-800 bg-amber-50/80 px-2 py-1 rounded border border-amber-200/50 mt-1">
                                        <span className="font-semibold">Reason:</span> {refund.manual_review_reason}
                                    </p>
                                )}
                            </div>

                            {isOwner && refund.refund_method !== "upi" && refund.refund_method !== "bank_transfer" && refund.refund_method !== "cash" && (
                            <div className="shrink-0 flex items-center gap-2">
                                <Button
                                    size="sm"
                                    variant="outline"
                                    onClick={() => handleReconcile(refund.id)}
                                    disabled={reconcilingId === refund.id}
                                    isLoading={reconcilingId === refund.id}
                                    leftIcon={<RefreshCw className={`w-3.5 h-3.5 ${reconcilingId === refund.id ? "animate-spin" : ""}`} />}
                                >
                                    Reconcile
                                </Button>
                                {canMarkFailed(refund) && (
                                    <Button
                                        size="sm"
                                        variant="outline"
                                        onClick={() => setFailing(refund)}
                                        leftIcon={<XCircle className="w-3.5 h-3.5" />}
                                    >
                                        Mark failed
                                    </Button>
                                )}
                            </div>
                            )}
                        </div>
                    ))}
                </div>
            )}

            {isOwner && refundablePayments.length > 0 && (
                <div className="border border-neutral-100 rounded-2xl overflow-hidden divide-y divide-neutral-100">
                    {refundablePayments.map((payment) => (
                        <div key={payment.id} className="p-4 bg-white flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                            <div className="text-xs text-neutral-600 space-y-0.5">
                                <p className="text-sm font-semibold text-neutral-900">
                                    {formatMoney(payment.amount, { showPaise: true })} paid
                                    {payment.duplicate_of_payment_id && <span className="ml-2 text-xs font-bold text-amber-700">Duplicate payment</span>}
                                </p>
                                <p>{formatPaise(refundableOf(payment), { showPaise: true })} can still be refunded.</p>
                            </div>
                            <Button size="sm" variant="outline" onClick={() => setRefunding(payment)}>Refund…</Button>
                        </div>
                    ))}
                </div>
            )}
        </div>
    );
}
