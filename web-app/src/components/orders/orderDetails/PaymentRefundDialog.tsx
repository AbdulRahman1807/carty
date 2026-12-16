import { useState } from "react";
import { toast } from "react-toastify/unstyled";
import { MANUAL_REFUND_METHODS, type ManualRefundMethod, type Payment } from "../../../api/order";
import PaymentAPI from "../../../api/payment";
import { refundableOf, refundNotAllowed } from "../../../lib/adminOrder";
import { formatMoney, formatPaise, paiseToDecimal, toPaise } from "../../../lib/money";
import { apiErrorMessage } from "../../../utils/apiError";
import Button from "../../ui/Button";
import Modal from "../../ui/Modal";

interface Props {
    payment: Payment;
    onClose: () => void;
    onRefunded: () => void;
}

/**
 * The owner refunds a payment: a duplicate or late payment, or part of an order's money. A payment
 * collected in cash on delivery isn't Razorpay's to refund, so the owner records how they paid the
 * customer back. The idempotency key is made once, when the dialog opens, so pressing Refund again
 * after a slow answer can't refund twice.
 */
export default function PaymentRefundDialog({ payment, onClose, onRefunded }: Props) {
    const [idempotencyKey] = useState(() => `refund-${crypto.randomUUID()}`);
    const remaining = refundableOf(payment);
    const [amount, setAmount] = useState(paiseToDecimal(remaining));
    const [reason, setReason] = useState(payment.duplicate_of_payment_id ? "Duplicate payment" : "");
    const [method, setMethod] = useState<ManualRefundMethod | "">("");
    const [reference, setReference] = useState("");
    const [saving, setSaving] = useState(false);

    const byHand = payment.provider === "cash_on_delivery";
    const amountInvalid = refundNotAllowed(amount, paiseToDecimal(remaining), true) || toPaise(amount) < 1 || toPaise(amount) > remaining;
    const canSubmit = !amountInvalid && (!byHand || method !== "");

    const submit = async () => {
        setSaving(true);
        try {
            const response = await PaymentAPI.refund({
                payment_id: payment.id,
                amount: paiseToDecimal(toPaise(amount)),
                reason: reason.trim() || undefined,
                ...(byHand ? { refund_method: method, refund_reference: reference.trim() || undefined } : {}),
            }, idempotencyKey);
            toast.success(response.message || "Refund started.");
            onRefunded();
            onClose();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "The refund didn't go through"));
        } finally {
            setSaving(false);
        }
    };

    return (
        <Modal
            isOpen
            onClose={saving ? () => {} : onClose}
            size="sm"
            title="Refund this payment"
            description={`${formatMoney(payment.amount, { showPaise: true })} paid, ${formatPaise(remaining, { showPaise: true })} left to refund.`}
            footer={(
                <div className="flex justify-end gap-2">
                    <Button variant="outline" onClick={onClose} disabled={saving}>Cancel</Button>
                    <Button onClick={submit} isLoading={saving} disabled={!canSubmit}>Refund {amountInvalid ? "" : formatPaise(toPaise(amount), { showPaise: true })}</Button>
                </div>
            )}
        >
            <div className="space-y-3 text-sm">
                <label className="block">
                    <span className="block text-xs font-semibold text-neutral-700 mb-1">Amount (₹)</span>
                    <input
                        inputMode="decimal"
                        value={amount}
                        onChange={(e) => setAmount(e.target.value)}
                        aria-invalid={amountInvalid}
                        className="w-full rounded-lg border border-neutral-300 py-1.5 px-2"
                    />
                </label>
                <label className="block">
                    <span className="block text-xs font-semibold text-neutral-700 mb-1">Reason (optional)</span>
                    <input
                        maxLength={500}
                        value={reason}
                        onChange={(e) => setReason(e.target.value)}
                        className="w-full rounded-lg border border-neutral-300 py-1.5 px-2"
                    />
                </label>
                {byHand ? (
                    <>
                        <p className="text-xs text-neutral-600">
                            This was paid in cash on delivery, so it can't be refunded online. Pay the customer back yourself, then record how.
                        </p>
                        <label className="block">
                            <span className="block text-xs font-semibold text-neutral-700 mb-1">Refunded by</span>
                            <select
                                value={method}
                                onChange={(e) => setMethod(e.target.value as ManualRefundMethod | "")}
                                className="w-full rounded-lg border border-neutral-300 py-1.5 px-2 bg-white"
                            >
                                <option value="">Choose</option>
                                {MANUAL_REFUND_METHODS.map((m) => (
                                    <option key={m.value} value={m.value}>{m.label}</option>
                                ))}
                            </select>
                        </label>
                        <label className="block">
                            <span className="block text-xs font-semibold text-neutral-700 mb-1">Reference (UPI or bank transfer, optional)</span>
                            <input
                                maxLength={100}
                                value={reference}
                                onChange={(e) => setReference(e.target.value)}
                                className="w-full rounded-lg border border-neutral-300 py-1.5 px-2"
                            />
                        </label>
                    </>
                ) : (
                    <p className="text-xs text-neutral-600">The money goes back to the customer through Razorpay.</p>
                )}
            </div>
        </Modal>
    );
}
