import { Package } from "lucide-react";
import type { Order } from "../../../api/order";
import { includedGstNote, isTaxInclusive } from "../../../utils/tax";
import { formatMoney, toPaise } from "../../../lib/money";

/** The order's lines and totals. */
export default function OrderItemsTable({ order }: { order: Order }) {
    return (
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
    );
}
