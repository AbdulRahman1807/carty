import { AlertTriangle, Banknote } from "lucide-react";
import type { Order } from "../../../api/order";
import { formatMoney, type Money } from "../../../lib/money";

interface Props {
    order: Order;
    hasDiscrepancy: boolean;
    isCashOnDelivery: boolean;
    amountDueOnDelivery: Money | null;
}

/** The order's customer, delivery address and number, with a warning when its money needs a look. */
export default function OrderOverview({ order, hasDiscrepancy, isCashOnDelivery, amountDueOnDelivery }: Props) {
    return (
        <>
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
        </>
    );
}
