import { CheckCircle } from "lucide-react";
import type { Order } from "../../../api/order";
import { formatMoney, type Money } from "../../../lib/money";

interface Props {
    order: Order;
    isCashOnDelivery: boolean;
    amountDueOnDelivery: Money | null;
}

/** Whether the order is paid, or what the courier still has to collect. */
export default function PaymentStatusCard({ order, isCashOnDelivery, amountDueOnDelivery }: Props) {
    return (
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
    );
}
