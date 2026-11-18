import { useState } from "react";
import { Order, RefundOperation } from "../../api/order";
import { AdminRefundAPI } from "../../api/adminRefund";
import Button from "../ui/Button";
import {
    Package,
    Truck,
    CheckCircle,
    XCircle,
    Clock,
    AlertTriangle,
    RefreshCw,
    ShieldAlert,
    ArrowDownCircle,
} from "lucide-react";
import { toast } from "react-toastify/unstyled";
import { includedGstNote, isTaxInclusive } from "../../utils/tax";
import OrderGstDetails from "./OrderGstDetails";
import OrderReturnsPanel from "./OrderReturnsPanel";
import { useAuth } from "../../contexts/AuthContext";
import { formatMoney, toPaise } from "../../lib/money";

interface Props {
    order: Order;
    onUpdateStatus: (status: string) => void;
    /** Reload the order after a change made inside the modal (a return being handled). */
    onChanged?: () => void;
    isLoading?: boolean;
}

/** Statuses the status buttons don't change: final ones, and returns (handled in the Returns section). */
const LOCKED_STATUSES = ["cancelled", "delivered", "return_requested", "return_approved", "return_rejected", "returned"];

export default function OrderDetailsModal({ order, onUpdateStatus, onChanged, isLoading }: Props) {
    const [reconcilingId, setReconcilingId] = useState<number | null>(null);
    // Resolving a payment review and reconciling refunds are the owner's; staff can still cancel.
    const { isOwner } = useAuth();
    const awaitingPaymentReview = order?.status === "payment_requires_review";

    const statuses = [
        { value: "pending", label: "Pending", icon: Clock, color: "text-amber-600 bg-amber-50" },
        { value: "confirmed", label: "Confirmed", icon: CheckCircle, color: "text-blue-600 bg-blue-50" },
        { value: "shipped", label: "Shipped", icon: Truck, color: "text-indigo-600 bg-indigo-50" },
        { value: "delivered", label: "Delivered", icon: CheckCircle, color: "text-green-600 bg-green-50" },
        { value: "cancelled", label: "Cancelled", icon: XCircle, color: "text-red-600 bg-red-50" },
    ];
    const isLocked = LOCKED_STATUSES.includes(order?.status);

    const refundOperations: RefundOperation[] = [
        ...(order?.refund_operations || []),
        ...(order?.payments?.flatMap((p) => p.refund_operations || []) || []),
    ].filter((op, idx, arr) => arr.findIndex((x) => x.id === op.id) === idx);

    const hasDiscrepancy =
        order?.status === "payment_requires_review" ||
        order?.payments?.some((p) => p.financial_discrepancy || p.requires_manual_review) ||
        refundOperations.some((r) => r.financial_discrepancy || r.requires_manual_review);

    const handleReconcile = async (refundId: number) => {
        setReconcilingId(refundId);
        try {
            const response = await AdminRefundAPI.reconcile(refundId);
            toast.info(response.message || `Reconciliation queued for refund #${refundId} (HTTP 202 Accepted)`);
        } catch (err: any) {
            toast.error(err?.message || "Failed to initiate reconciliation");
        } finally {
            setReconcilingId(null);
        }
    };

    return (
        <div className="space-y-8">
            {/* Discrepancy & Manual Review Alert Banner */}
            {hasDiscrepancy && (
                <div className="bg-amber-50 border border-amber-200 rounded-2xl p-4 text-amber-900 flex items-start gap-3">
                    <AlertTriangle className="w-5 h-5 text-amber-600 mt-0.5 shrink-0" />
                    <div>
                        <h4 className="font-bold text-sm">Financial Discrepancy & Manual Review Required</h4>
                        <p className="text-xs text-amber-700 mt-1">
                            This order has an unresolved financial discrepancy, an ambiguous gateway status, or a flagged refund requiring manual operator attention.
                        </p>
                    </div>
                </div>
            )}

            {/* Header Info */}
            <div className="grid grid-cols-1 md:grid-cols-3 gap-6 bg-white p-6 rounded-2xl border border-neutral-100 shadow-sm">
                <div>
                    <h3 className="text-xs font-semibold text-neutral-400 uppercase tracking-wider mb-2">
                        Recipient & Customer
                    </h3>
                    <p className="font-bold text-neutral-900">
                        {order?.shipping_address?.full_name || order?.user?.name || "Customer"}
                    </p>
                    <p className="text-sm text-neutral-600">
                        {order?.shipping_address?.email || order?.user?.email_address || "N/A"}
                    </p>
                    {order?.shipping_address?.phone && (
                        <p className="text-sm text-neutral-600">
                            📞 {order.shipping_address.phone}
                        </p>
                    )}
                </div>

                <div>
                    <h3 className="text-xs font-semibold text-neutral-400 uppercase tracking-wider mb-2">
                        Delivery Address
                    </h3>
                    {order?.shipping_address?.address ? (
                        <div className="text-sm text-neutral-700 leading-relaxed">
                            <p className="font-medium text-neutral-900">{order.shipping_address.address}</p>
                            <p>{[order.shipping_address.city, order.shipping_address.state].filter(Boolean).join(", ")}</p>
                            <p className="font-mono text-xs text-neutral-500">PIN: {order.shipping_address.zip_code}</p>
                        </div>
                    ) : (
                        <p className="text-sm text-neutral-400 italic">No delivery address recorded</p>
                    )}
                </div>

                <div>
                    <h3 className="text-xs font-semibold text-neutral-400 uppercase tracking-wider mb-2">
                        Order Details
                    </h3>
                    <p className="font-mono font-bold text-sm text-neutral-900">
                        #{order?.order_number}
                    </p>
                    <p className="text-sm text-neutral-600 mt-1">
                        {order?.created_at
                            ? new Date(order.created_at).toLocaleString("en-IN", {
                                  day: "numeric",
                                  month: "short",
                                  year: "numeric",
                                  hour: "2-digit",
                                  minute: "2-digit",
                              })
                            : "N/A"}
                    </p>
                    <p className="text-xs text-neutral-500 capitalize mt-1">
                        Status: <span className="font-semibold text-neutral-800">{order?.status?.replace(/_/g, " ")}</span> · Payment: <span className="font-semibold text-neutral-800">{order?.payment_status}</span>
                    </p>
                </div>
            </div>

            {/* Status Manager */}
            <div className="bg-neutral-50 rounded-2xl p-6 border border-neutral-100">
                <h3 className="text-sm font-semibold text-neutral-900 mb-4">
                    Update Order Status
                </h3>
                {awaitingPaymentReview && !isOwner && (
                    <p className="text-xs text-amber-700 mb-3">
                        Only the store owner can resolve a payment review. You can still cancel the order, which refunds the customer.
                    </p>
                )}
                <div className="flex flex-wrap gap-2">
                    {statuses.map((s) => {
                        const Icon = s.icon;
                        const isActive = order?.status === s.value;
                        const ownerOnly = awaitingPaymentReview && !isOwner && s.value !== "cancelled";

                        return (
                            <button
                                key={s.value}
                                onClick={() => onUpdateStatus(s.value)}
                                disabled={isLoading || isActive || isLocked || ownerOnly}
                                className={`flex items-center gap-2 px-4 py-2 rounded-xl text-sm font-medium transition-all border ${
                                    isActive
                                        ? `${s.color} border-current shadow-sm`
                                        : "bg-white border-neutral-200 text-neutral-600 hover:border-neutral-300 hover:bg-neutral-50"
                                } disabled:opacity-50`}
                            >
                                <Icon className="w-4 h-4" />
                                {s.label}
                            </button>
                        );
                    })}
                </div>
            </div>

            {/* Items List */}
            <div>
                <h3 className="text-sm font-semibold text-neutral-900 mb-4 flex items-center gap-2">
                    <Package className="w-4 h-4" />
                    Order Items ({order?.order_items?.length ?? 0})
                </h3>

                <div className="border border-neutral-100 rounded-2xl overflow-hidden">
                    <table className="w-full text-sm">
                        <thead className="bg-neutral-50 text-neutral-500 font-medium">
                            <tr>
                                <th className="px-4 py-3 text-left">Product</th>
                                <th className="px-4 py-3 text-right">Price</th>
                                <th className="px-4 py-3 text-center">Qty</th>
                                <th className="px-4 py-3 text-right">Total</th>
                            </tr>
                        </thead>

                        <tbody className="divide-y divide-neutral-100">
                            {order?.order_items?.map((item) => (
                                <tr key={item.id}>
                                    <td className="px-4 py-4 font-medium text-neutral-900">
                                        <p>{item.product_name ?? "Unknown Product"}</p>
                                        {item.variant_name && (
                                            <p className="text-xs text-neutral-500 font-normal mt-0.5">
                                                Variant: {item.variant_name}
                                            </p>
                                        )}
                                    </td>

                                    <td className="px-4 py-4 text-right text-neutral-600">
                                        {formatMoney(item.price, { showPaise: true })}
                                    </td>

                                    <td className="px-4 py-4 text-center text-neutral-600">
                                        {item.quantity}
                                    </td>

                                    <td className="px-4 py-4 text-right font-bold text-neutral-900">
                                        {formatMoney(item.total, { showPaise: true })}
                                    </td>
                                </tr>
                            ))}
                        </tbody>

                        <tfoot className="bg-neutral-50 border-t border-neutral-200">
                            <tr>
                                <td colSpan={3} className="px-4 py-2 text-right text-xs text-neutral-500">
                                    Subtotal
                                </td>
                                <td className="px-4 py-2 text-right text-xs font-semibold text-neutral-900">
                                    {formatMoney(order?.subtotal, { showPaise: true })}
                                </td>
                            </tr>
                            {toPaise(order?.shipping_fee) > 0 && (
                                <tr>
                                    <td colSpan={3} className="px-4 py-1.5 text-right text-xs text-neutral-500">
                                        Shipping Fee
                                    </td>
                                    <td className="px-4 py-1.5 text-right text-xs font-semibold text-neutral-900">
                                        {formatMoney(order?.shipping_fee, { showPaise: true })}
                                    </td>
                                </tr>
                            )}
                            {toPaise(order?.discount) > 0 && (
                                <tr>
                                    <td colSpan={3} className="px-4 py-1.5 text-right text-xs text-emerald-600">
                                        Discount {order?.coupon_code ? `(${order.coupon_code})` : ""}
                                    </td>
                                    <td className="px-4 py-1.5 text-right text-xs font-semibold text-emerald-600">
                                        -{formatMoney(order?.discount, { showPaise: true })}
                                    </td>
                                </tr>
                            )}
                            {toPaise(order?.tax) > 0 && !isTaxInclusive(order) && (
                                <tr>
                                    <td colSpan={3} className="px-4 py-1.5 text-right text-xs text-neutral-500">
                                        GST
                                    </td>
                                    <td className="px-4 py-1.5 text-right text-xs font-semibold text-neutral-900">
                                        {formatMoney(order?.tax, { showPaise: true })}
                                    </td>
                                </tr>
                            )}
                            <tr className="border-t border-neutral-200 font-bold">
                                <td colSpan={3} className="px-4 py-3 text-right text-neutral-900">
                                    Total Amount
                                </td>
                                <td className="px-4 py-3 text-right text-lg text-primary-600">
                                    {formatMoney(order?.total, { showPaise: true })}
                                </td>
                            </tr>
                            {toPaise(order?.tax) > 0 && isTaxInclusive(order) && (
                                <tr>
                                    <td colSpan={4} className="px-4 pb-3 -mt-1 text-right text-xs text-neutral-500">
                                        {includedGstNote(order?.tax)}
                                    </td>
                                </tr>
                            )}
                        </tfoot>
                    </table>
                </div>
            </div>

            <OrderGstDetails order={order} />

            {/* Payment Status & Details */}
            <div className="flex items-center justify-between p-4 bg-primary-50 rounded-2xl border border-primary-100">
                <div className="flex items-center gap-3">
                    <div
                        className={`w-10 h-10 rounded-full flex items-center justify-center ${
                            order?.payment_status === "paid"
                                ? "bg-green-100 text-green-600"
                                : order?.payment_status === "partially_refunded"
                                ? "bg-amber-100 text-amber-600"
                                : "bg-primary-100 text-primary-600"
                        }`}
                    >
                        <CheckCircle className="w-5 h-5" />
                    </div>

                    <div>
                        <p className="text-xs font-semibold text-primary-600 uppercase tracking-wider">
                            Payment Status
                        </p>
                        <p className="font-bold text-neutral-900 capitalize">
                            {order?.payment_status?.replace("_", " ") ?? "unpaid"}
                        </p>
                    </div>
                </div>

            </div>

            <OrderReturnsPanel returns={order?.order_returns ?? []} onChanged={() => onChanged?.()} />

            {/* Refund Ledger & Reconciliation Section */}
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

                                {isOwner && (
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
        </div>
    );
}
