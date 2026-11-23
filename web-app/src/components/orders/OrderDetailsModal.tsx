import { useEffect, useState } from "react";
import OrderAPI, { MANUAL_REFUND_METHODS, Order, RefundOperation, type Courier, type StatusChange } from "../../api/order";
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
    Banknote,
    Undo2,
} from "lucide-react";
import { toast } from "react-toastify/unstyled";
import { includedGstNote, isTaxInclusive } from "../../utils/tax";
import OrderGstDetails from "./OrderGstDetails";
import OrderReturnsPanel from "./OrderReturnsPanel";
import { useAuth } from "../../contexts/useAuth";
import { formatMoney, toPaise } from "../../lib/money";
import ConfirmDialog from "../ui/ConfirmDialog";
import { apiErrorMessage } from "../../utils/apiError";

/** The ship form's courier choice when the courier isn't in the store's list. */
const OTHER_COURIER = "__other__";

interface Props {
    order: Order;
    onUpdateStatus: (change: StatusChange) => void;
    /** Reload the order after a change made inside the modal (a return being handled). */
    onChanged?: () => void;
    isLoading?: boolean;
}

/**
 * The status buttons offer only what the order lifecycle allows next (order.next_statuses, from
 * the server's state machine). Payment, return and review statuses follow their own workflows.
 */
const ACTIONS: Record<string, { label: string; icon: typeof Truck }> = {
    processing: { label: "Mark processing", icon: Clock },
    confirmed: { label: "Back to confirmed", icon: CheckCircle },
    shipped: { label: "Mark shipped", icon: Truck },
    delivered: { label: "Mark delivered", icon: CheckCircle },
    cancelled: { label: "Cancel order", icon: XCircle },
};

export default function OrderDetailsModal({ order, onUpdateStatus, onChanged, isLoading }: Props) {
    const [reconcilingId, setReconcilingId] = useState<number | null>(null);
    // Resolving a payment review and reconciling refunds are the owner's; staff can still cancel.
    const { isOwner } = useAuth();
    const awaitingPaymentReview = order?.status === "payment_requires_review";
    const nextStatuses = (order?.next_statuses ?? []).filter((status) => ACTIONS[status]);

    const [shipping, setShipping] = useState<{ courier: string; carrier_name: string; tracking_number: string; tracking_url: string } | null>(null);
    const [couriers, setCouriers] = useState<Courier[]>([]);
    const [cancelling, setCancelling] = useState(false);
    const [confirmingCashDelivery, setConfirmingCashDelivery] = useState(false);
    const [returning, setReturning] = useState<{ reason: string; restock: boolean } | null>(null);
    const [savingReturn, setSavingReturn] = useState(false);
    const isCashOnDelivery = order?.payment_method === "cash_on_delivery";
    const amountDueOnDelivery = toPaise(order?.amount_due_on_delivery) > 0 ? order?.amount_due_on_delivery : null;
    // Collected in cash, so returns are refunded by the team itself (not through Razorpay).
    const paidInCash = Boolean(order?.payments?.some((p) => p.provider === "cash_on_delivery" && p.status !== "pending"));

    // The couriers offered by the ship form (loaded once, when it first opens).
    useEffect(() => {
        if (!shipping || couriers.length > 0) return;
        OrderAPI.couriers()
            .then((res) => setCouriers(res.data ?? []))
            .catch(() => setCouriers([]));
    }, [shipping, couriers.length]);

    const selectedCourier = couriers.find((c) => c.name === shipping?.courier);

    const choose = (status: string) => {
        if (status === "shipped") {
            setShipping({
                courier: order?.carrier_name ? order.carrier_name : "",
                carrier_name: order?.carrier_name ?? "",
                tracking_number: order?.tracking_number ?? "",
                tracking_url: order?.tracking_url ?? "",
            });
        } else if (status === "cancelled") {
            setCancelling(true);
        } else if (status === "delivered" && amountDueOnDelivery) {
            setConfirmingCashDelivery(true);
        } else {
            onUpdateStatus({ status });
        }
    };

    const saveReturnToOrigin = async () => {
        if (!order || !returning) return;
        setSavingReturn(true);
        try {
            await OrderAPI.returnToOrigin(order.id, { reason: returning.reason.trim() || undefined, restock: returning.restock });
            toast.success(`Order ${order.order_number} marked as returned by the courier`);
            setReturning(null);
            onChanged?.();
        } catch (err) {
            toast.error(apiErrorMessage(err, "Could not record the returned parcel"));
        } finally {
            setSavingReturn(false);
        }
    };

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
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Failed to initiate reconciliation"));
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
                        Status: <span className="font-semibold text-neutral-800">{order?.status?.replace(/_/g, " ")}</span> · Payment: <span className="font-semibold text-neutral-800">{order?.payment_status?.replace(/_/g, " ")}</span>
                    </p>
                    {isCashOnDelivery && (
                        <p className="mt-2 inline-flex items-center gap-1.5 rounded-lg bg-emerald-50 border border-emerald-200 px-2 py-1 text-xs font-semibold text-emerald-800">
                            <Banknote className="w-3.5 h-3.5" />
                            Cash on delivery{amountDueOnDelivery ? `: collect ${formatMoney(amountDueOnDelivery, { showPaise: true })}` : ""}
                        </p>
                    )}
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
                {nextStatuses.length === 0 && !order?.can_return_to_origin ? (
                    <p className="text-sm text-neutral-500">
                        {order?.status === "pending"
                            ? "Waiting for the customer to pay. The order is confirmed when the payment arrives."
                            : order?.status === "cancelled"
                            ? "This order is cancelled."
                            : "Nothing to change here: this order's next steps come from its returns, payments or refunds."}
                    </p>
                ) : (
                    <div className="flex flex-wrap gap-2">
                        {nextStatuses.map((status) => {
                            const { label, icon: Icon } = ACTIONS[status];
                            const ownerOnly = awaitingPaymentReview && !isOwner && status !== "cancelled";
                            return (
                                <button
                                    key={status}
                                    onClick={() => choose(status)}
                                    disabled={isLoading || ownerOnly}
                                    className={`flex items-center gap-2 px-4 py-2 rounded-xl text-sm font-medium transition-all border bg-white disabled:opacity-50 ${
                                        status === "cancelled"
                                            ? "border-red-200 text-red-700 hover:bg-red-50"
                                            : "border-neutral-200 text-neutral-700 hover:border-neutral-300 hover:bg-neutral-50"
                                    }`}
                                >
                                    <Icon className="w-4 h-4" />
                                    {label}
                                </button>
                            );
                        })}
                        {order?.can_return_to_origin && (
                            <button
                                onClick={() => setReturning({ reason: "", restock: true })}
                                disabled={isLoading}
                                className="flex items-center gap-2 px-4 py-2 rounded-xl text-sm font-medium transition-all border bg-white disabled:opacity-50 border-amber-200 text-amber-800 hover:bg-amber-50"
                            >
                                <Undo2 className="w-4 h-4" />
                                Returned by courier
                            </button>
                        )}
                    </div>
                )}

                {returning && (
                    <div className="mt-4 rounded-xl border border-amber-200 bg-white p-4 space-y-3">
                        <div>
                            <p className="text-sm font-semibold text-neutral-900">The courier couldn't deliver this order (RTO)</p>
                            <p className="text-xs text-neutral-500 mt-0.5">
                                {isCashOnDelivery
                                    ? "The order is cancelled. It was never paid, so there's nothing to refund; its tax invoice is reversed with a credit note."
                                    : "The order is cancelled and the customer is refunded in full."}{" "}
                                The customer is emailed.
                            </p>
                        </div>
                        <input
                            aria-label="Why it couldn't be delivered"
                            placeholder="Why it couldn't be delivered (e.g. customer refused, not reachable)"
                            maxLength={500}
                            className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
                            value={returning.reason}
                            onChange={(e) => setReturning({ ...returning, reason: e.target.value })}
                        />
                        <label className="flex items-center gap-2 text-sm text-neutral-700">
                            <input
                                type="checkbox"
                                checked={returning.restock}
                                onChange={(e) => setReturning({ ...returning, restock: e.target.checked })}
                            />
                            Put the items back in stock
                        </label>
                        <div className="flex justify-end gap-2">
                            <Button size="sm" variant="outline" onClick={() => setReturning(null)} disabled={savingReturn}>Back</Button>
                            <Button size="sm" isLoading={savingReturn} onClick={saveReturnToOrigin}>Mark returned</Button>
                        </div>
                    </div>
                )}

                {shipping && (
                    <div className="mt-4 rounded-xl border border-neutral-200 bg-white p-4 space-y-3">
                        <p className="text-sm font-semibold text-neutral-900">Shipping details (emailed to the customer)</p>
                        <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                            <select
                                aria-label="Courier"
                                className="rounded-lg border border-neutral-300 px-3 py-2 text-sm bg-white"
                                value={
                                    couriers.some((c) => c.name === shipping.courier) || shipping.courier === ""
                                        ? shipping.courier
                                        : OTHER_COURIER
                                }
                                onChange={(e) => {
                                    const value = e.target.value;
                                    setShipping({
                                        ...shipping,
                                        courier: value === OTHER_COURIER ? OTHER_COURIER : value,
                                        carrier_name: value === OTHER_COURIER ? "" : value,
                                        tracking_url: "",
                                    });
                                }}
                            >
                                <option value="" disabled>Choose the courier</option>
                                {couriers.map((c) => (
                                    <option key={c.code} value={c.name}>{c.name}</option>
                                ))}
                                <option value={OTHER_COURIER}>Other courier</option>
                            </select>
                            <input aria-label="Tracking number" placeholder="Tracking (AWB) number" className="rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.tracking_number} onChange={(e) => setShipping({ ...shipping, tracking_number: e.target.value })} />
                            {selectedCourier ? (
                                <p className="text-xs text-neutral-500 self-center">
                                    {selectedCourier.links_to_shipment
                                        ? "The tracking link is made from the number."
                                        : `The link opens ${selectedCourier.name}'s tracking page, where the customer enters the number.`}
                                </p>
                            ) : (
                                <input aria-label="Tracking link" placeholder="Tracking link (optional)" className="rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.tracking_url} onChange={(e) => setShipping({ ...shipping, tracking_url: e.target.value })} />
                            )}
                        </div>
                        {!selectedCourier && shipping.courier !== "" && (
                            <input aria-label="Courier name" placeholder="Courier name" className="w-full sm:w-1/3 rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.carrier_name} onChange={(e) => setShipping({ ...shipping, carrier_name: e.target.value })} />
                        )}
                        <div className="flex justify-end gap-2">
                            <Button size="sm" variant="outline" onClick={() => setShipping(null)} disabled={isLoading}>Back</Button>
                            <Button
                                size="sm"
                                isLoading={isLoading}
                                disabled={!shipping.carrier_name.trim() || !shipping.tracking_number.trim()}
                                onClick={() => {
                                    onUpdateStatus({
                                        status: "shipped",
                                        carrier_name: shipping.carrier_name.trim(),
                                        tracking_number: shipping.tracking_number.trim(),
                                        // A listed courier's link is built by the server from the number.
                                        tracking_url: selectedCourier ? undefined : shipping.tracking_url.trim() || undefined,
                                    });
                                    setShipping(null);
                                }}
                            >
                                Mark shipped
                            </Button>
                        </div>
                    </div>
                )}

                <ConfirmDialog
                    isOpen={confirmingCashDelivery}
                    onClose={() => setConfirmingCashDelivery(false)}
                    onConfirm={() => {
                        onUpdateStatus({ status: "delivered" });
                        setConfirmingCashDelivery(false);
                    }}
                    title={`Mark ${order?.order_number ?? ""} delivered?`}
                    message={`This records that the courier collected ${formatMoney(amountDueOnDelivery, { showPaise: true })} in cash, and marks the order paid.`}
                    confirmText="Delivered, cash collected"
                    cancelText="Back"
                    variant="info"
                    isLoading={isLoading}
                />

                <ConfirmDialog
                    isOpen={cancelling}
                    onClose={() => setCancelling(false)}
                    onConfirm={() => {
                        onUpdateStatus({ status: "cancelled", notes: "Cancelled by the store team" });
                        setCancelling(false);
                    }}
                    title={`Cancel order ${order?.order_number ?? ""}?`}
                    message={
                        order?.payment_status === "paid" || order?.payment_status === "partially_refunded"
                            ? "The items go back into stock and the customer is refunded in full. This can't be undone."
                            : "The items go back into stock. This can't be undone."
                    }
                    confirmText="Cancel order"
                    cancelText="Keep order"
                    variant="danger"
                    isLoading={isLoading}
                />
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
                            {amountDueOnDelivery
                                ? `Cash on delivery: ${formatMoney(amountDueOnDelivery, { showPaise: true })} to collect`
                                : `${order?.payment_status?.replace("_", " ") ?? "unpaid"}${isCashOnDelivery ? " (cash on delivery)" : ""}`}
                        </p>
                    </div>
                </div>

            </div>

            <OrderReturnsPanel returns={order?.order_returns ?? []} onChanged={() => onChanged?.()} paidInCash={paidInCash} />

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
        </div>
    );
}
