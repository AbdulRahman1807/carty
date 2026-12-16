import type { Order, StatusChange } from "../../api/order";
import OrderGstDetails from "./OrderGstDetails";
import OrderReturnsPanel from "./OrderReturnsPanel";
import { amountDueOnDelivery, hasDiscrepancy, paidInCash, refundablePayments, refundOperationsOf } from "../../lib/adminOrder";
import OrderOverview from "./orderDetails/OrderOverview";
import StatusManager from "./orderDetails/StatusManager";
import OrderItemsTable from "./orderDetails/OrderItemsTable";
import PaymentStatusCard from "./orderDetails/PaymentStatusCard";
import RefundLedger from "./orderDetails/RefundLedger";

interface Props {
    order: Order;
    onUpdateStatus: (change: StatusChange) => Promise<boolean>;
    /** Reload the order after a change made inside the modal (a return being handled). */
    onChanged?: () => void;
    isLoading?: boolean;
}

/*
 * The admin's view of one order: who and where, moving its status on, its items and totals,
 * GST, payment, returns and refunds. The rules are in lib/adminOrder and the sections in
 * ./orderDetails.
 */
export default function OrderDetailsModal({ order, onUpdateStatus, onChanged, isLoading }: Props) {
    const isCashOnDelivery = order?.payment_method === "cash_on_delivery";
    const amountDue = amountDueOnDelivery(order);
    const refundOperations = refundOperationsOf(order);

    return (
        <div className="space-y-8">
            <OrderOverview
                order={order}
                hasDiscrepancy={hasDiscrepancy(order, refundOperations)}
                isCashOnDelivery={isCashOnDelivery}
                amountDueOnDelivery={amountDue}
            />

            {/* Status Manager */}
            <StatusManager
                order={order}
                onUpdateStatus={onUpdateStatus}
                onChanged={onChanged}
                isLoading={isLoading}
                isCashOnDelivery={isCashOnDelivery}
                amountDueOnDelivery={amountDue}
            />

            {/* Items List */}
            <OrderItemsTable order={order} />

            <OrderGstDetails order={order} />

            {/* Payment Status & Details */}
            <PaymentStatusCard order={order} isCashOnDelivery={isCashOnDelivery} amountDueOnDelivery={amountDue} />

            <OrderReturnsPanel returns={order?.order_returns ?? []} onChanged={() => onChanged?.()} paidInCash={paidInCash(order)} />

            {/* Refund Ledger & Reconciliation Section */}
            <RefundLedger refundOperations={refundOperations} refundablePayments={refundablePayments(order)} onChanged={() => onChanged?.()} />
        </div>
    );
}
