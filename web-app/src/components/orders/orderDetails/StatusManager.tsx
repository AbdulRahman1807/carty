import { useEffect, useState } from "react";
import { CheckCircle, Clock, Truck, Undo2, XCircle } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import OrderAPI, { type Courier, type Order, type StatusChange } from "../../../api/order";
import { useAuth } from "../../../contexts/useAuth";
import { formatMoney, type Money } from "../../../lib/money";
import { apiErrorMessage } from "../../../utils/apiError";
import ConfirmDialog from "../../ui/ConfirmDialog";
import ShipForm, { type ShippingDraft } from "./ShipForm";
import ReturnToOriginForm, { type ReturnDraft } from "./ReturnToOriginForm";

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

interface Props {
    order: Order;
    onUpdateStatus: (change: StatusChange) => Promise<boolean>;
    onChanged?: () => void;
    isLoading?: boolean;
    isCashOnDelivery: boolean;
    amountDueOnDelivery: Money | null;
}

/** Moving the order on: the next statuses, shipping it, cancelling it, or a parcel returned undelivered. */
export default function StatusManager({ order, onUpdateStatus, onChanged, isLoading, isCashOnDelivery, amountDueOnDelivery }: Props) {
    // Resolving a payment review is the owner's; staff can still cancel.
    const { isOwner } = useAuth();
    const awaitingPaymentReview = order?.status === "payment_requires_review";
    const nextStatuses = (order?.next_statuses ?? []).filter((status) => ACTIONS[status]);

    const [shipping, setShipping] = useState<ShippingDraft | null>(null);
    const [couriers, setCouriers] = useState<Courier[]>([]);
    const [cancelling, setCancelling] = useState(false);
    const [confirmingCashDelivery, setConfirmingCashDelivery] = useState(false);
    const [returning, setReturning] = useState<ReturnDraft | null>(null);
    const [savingReturn, setSavingReturn] = useState(false);

    // The couriers offered by the ship form (loaded once, when it first opens).
    useEffect(() => {
        if (!shipping || couriers.length > 0) return;
        OrderAPI.couriers()
            .then((res) => setCouriers(res.data ?? []))
            .catch(() => setCouriers([]));
    }, [shipping, couriers.length]);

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

    return (
        <div className="bg-neutral-50 rounded-2xl p-6 border border-neutral-100">
            <h3 className="text-sm font-semibold text-neutral-900 mb-4">
                Update Order Status
            </h3>
            {awaitingPaymentReview && !isOwner && (
                <p className="text-xs text-amber-700 mb-3">
                    Only the store owner can resolve a payment review.
                    {nextStatuses.includes("cancelled") && " You can still cancel the order, which refunds the customer."}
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
                <ReturnToOriginForm
                    returning={returning}
                    setReturning={setReturning}
                    isCashOnDelivery={isCashOnDelivery}
                    saving={savingReturn}
                    onSave={saveReturnToOrigin}
                />
            )}

            {shipping && (
                <ShipForm shipping={shipping} setShipping={setShipping} couriers={couriers} isLoading={isLoading} onUpdateStatus={onUpdateStatus} />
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
    );
}
