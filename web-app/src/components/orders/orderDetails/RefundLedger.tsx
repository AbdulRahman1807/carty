import { useState } from "react";
import { AlertTriangle, ArrowDownCircle, RefreshCw, ShieldAlert } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import { MANUAL_REFUND_METHODS, type RefundOperation } from "../../../api/order";
import { AdminRefundAPI } from "../../../api/adminRefund";
import { useAuth } from "../../../contexts/useAuth";
import { formatMoney } from "../../../lib/money";
import { apiErrorMessage } from "../../../utils/apiError";
import Button from "../../ui/Button";

/** The order's refunds, with a Reconcile button for the owner on each gateway refund. */
export default function RefundLedger({ refundOperations }: { refundOperations: RefundOperation[] }) {
    const [reconcilingId, setReconcilingId] = useState<number | null>(null);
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

    return (
        <div className="space-y-4">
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
                            </div>
                            )}
                        </div>
                    ))}
                </div>
            )}
        </div>
    );
}
