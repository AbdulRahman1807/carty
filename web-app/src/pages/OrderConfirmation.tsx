import { useCallback, useState } from 'react';
import { useLocation, useParams } from 'react-router';
import { useAuth } from '../contexts/useAuth';
import { useOrderConfirmation } from '../hooks/useOrderConfirmation';
import { orderService } from '../services/orderService';
import { toast } from 'react-toastify/unstyled';
import { apiErrorMessage } from '../utils/apiError';
import { saveBlob } from '../utils/download';
import ReturnRequestModal from '../components/orders/ReturnRequestModal';
import OrderReturnSummary from '../components/orders/OrderReturnSummary';
import { isStoreTeam } from '../utils/roles';
import { confirmationState } from '../lib/orderConfirmation';
import { ConfirmationError, ConfirmationLoading } from '../components/orderConfirmation/ConfirmationStates';
import ConfirmationHero from '../components/orderConfirmation/ConfirmationHero';
import PurchasedItems from '../components/orderConfirmation/PurchasedItems';
import PaymentBreakdown from '../components/orderConfirmation/PaymentBreakdown';
import ShippingDetails from '../components/orderConfirmation/ShippingDetails';
import NextSteps from '../components/orderConfirmation/NextSteps';
import ConfirmDialog from '../components/ui/ConfirmDialog';
import { useCancelOrder } from '../hooks/useCancelOrder';
import { canCancelOrder } from '../lib/customerOrders';
import { useResumePayment } from '../hooks/useResumePayment';
import { usePaymentConfirmationWait } from '../hooks/usePaymentConfirmationWait';

/*
 * The receipt a customer lands on after checkout (and comes back to from emails): how the order
 * stands, paying for it if it's unpaid, its items and totals, and its documents. The order's
 * types and status rules are in lib/orderConfirmation, loading it in hooks/useOrderConfirmation,
 * and each card in components/orderConfirmation.
 */
export default function OrderConfirmation() {
  const { orderNumber } = useParams<{ orderNumber: string }>();
  const { isAuthenticated, user } = useAuth();
  const [returnOpen, setReturnOpen] = useState(false);
  const { order, loading, errorCode, errorMessage, fetchOrder, getGuestToken } = useOrderConfirmation(orderNumber);
  // A guest cancels from here with the order's guest token; a signed-in customer from their account.
  const cancelOrder = useCancelOrder(async () => { await fetchOrder(true); }, getGuestToken);

  // Checkout just heard that the bank is still confirming the payment, or couldn't check it:
  // the customer has been charged, so the receipt waits for the bank instead of offering to pay
  // again (the order's payment_awaiting_capture says the same once the server knows).
  const location = useLocation();
  const navigation = location.state as { paymentProcessing?: boolean; paymentVerifyError?: boolean } | null;
  const [paymentPending, setPaymentPending] = useState(Boolean(navigation?.paymentProcessing || navigation?.paymentVerifyError));
  const refreshOrder = useCallback(() => fetchOrder(true), [fetchOrder]);
  const payment = useResumePayment(refreshOrder, { getGuestToken, onPaymentPending: () => setPaymentPending(true) });
  const confirmingPayment = Boolean(order && confirmationState(order, new Date(), { paymentPending }).isConfirmingPayment);
  const confirmationWait = usePaymentConfirmationWait(confirmingPayment, refreshOrder);
  // Which document is downloading: "invoice", or a credit note's id.
  const [downloading, setDownloading] = useState<'invoice' | number | null>(null);

  // The GST tax invoice, or one of its credit notes, as the server's PDF.
  const downloadDocument = async (target: 'invoice' | number) => {
    if (!orderNumber) return;
    setDownloading(target);
    try {
      const token = getGuestToken();
      const { blob, filename } = target === 'invoice'
        ? await orderService.downloadInvoice(orderNumber, token)
        : await orderService.downloadCreditNote(orderNumber, target, token);
      saveBlob(blob, filename);
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Couldn't download the document"));
    } finally {
      setDownloading(null);
    }
  };

  if (loading) return <ConfirmationLoading />;

  if (errorCode || !order) {
    return <ConfirmationError errorCode={errorCode} errorMessage={errorMessage} orderNumber={orderNumber} onRetry={() => fetchOrder()} />;
  }

  const state = confirmationState(order, new Date(), { paymentPending });

  return (
    <div className="min-h-screen bg-neutral-50 py-8 sm:py-12 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto space-y-6">

        {/* ── Status Banner / Hero Card ── */}
        <ConfirmationHero
          order={order}
          state={state}
          retryingPayment={payment.payingOrderId === order.id}
          onCompletePayment={() => payment.resumePayment(order)}
          onCheckForUpdates={confirmingPayment ? confirmationWait.checkAgain : refreshOrder}
          gaveUpWaiting={confirmationWait.gaveUp}
        />

        {/* ── Main Content Grid ── */}
        <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">

          {/* Left Column: Itemized Products & Financial Breakdown (2 Cols) */}
          <div className="lg:col-span-2 space-y-6">
            <PurchasedItems order={order} isAuthenticated={isAuthenticated} />
            <OrderReturnSummary returns={order.order_returns || []} />
            <PaymentBreakdown order={order} state={state} />
          </div>

          {/* Right Column: Shipping & Delivery Info (1 Col) */}
          <div className="space-y-6">
            <ShippingDetails order={order} />
            <NextSteps
              order={order}
              state={state}
              isAuthenticated={isAuthenticated}
              canRequestReturn={Boolean(!isStoreTeam(user) && order.return_options?.eligible)}
              onRequestReturn={() => setReturnOpen(true)}
              canCancel={!isAuthenticated && canCancelOrder(order)}
              cancelling={cancelOrder.cancellingId !== null}
              onCancel={() => cancelOrder.ask(order)}
              downloading={downloading}
              onDownload={downloadDocument}
            />
          </div>
        </div>

      </div>

      <ConfirmDialog
        isOpen={cancelOrder.isQuestionOpen}
        onClose={cancelOrder.dismiss}
        onConfirm={cancelOrder.confirm}
        title="Cancel Order"
        message={cancelOrder.question}
        confirmText="Cancel Order"
        cancelText="Keep Order"
        variant="danger"
        isLoading={cancelOrder.cancellingId !== null}
      />

      {returnOpen && order.return_options && (
        <ReturnRequestModal
          isOpen
          order={{ ...order, return_options: order.return_options }}
          onClose={() => setReturnOpen(false)}
          onRequested={() => fetchOrder()}
          guestToken={isAuthenticated ? undefined : getGuestToken()}
        />
      )}
    </div>
  );
}
