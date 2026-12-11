import { useState } from 'react';
import { useParams } from 'react-router';
import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import { useOrderConfirmation } from '../hooks/useOrderConfirmation';
import { orderService } from '../services/orderService';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import { toast } from 'react-toastify/unstyled';
import type { RazorpaySuccessResponse } from '../types/razorpay';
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
  const { config: storefront, organization } = useStorefront();
  const { order, loading, errorCode, errorMessage, fetchOrder, getGuestToken } = useOrderConfirmation(orderNumber);
  // A guest cancels from here with the order's guest token; a signed-in customer from their account.
  const cancelOrder = useCancelOrder(async () => { await fetchOrder(true); }, getGuestToken);

  const [retryingPayment, setRetryingPayment] = useState(false);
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

  const handleCompletePayment = async () => {
    if (!order) return;
    setRetryingPayment(true);

    try {
      const token = getGuestToken();
      // Step 1: Idempotently get or reuse Razorpay gateway order
      const paymentRes = await PaymentAPI.createOrder(order.id, token);
      if (!paymentRes.success || !paymentRes.data) {
        toast.error(paymentRes.message || 'Failed to initialize payment gateway. Please try again.');
        fetchOrder(true);
        return;
      }

      const paymentData = paymentRes.data;

      // Step 2: Ensure Razorpay SDK is loaded
      const isLoaded = await loadRazorpayScript();
      if (!isLoaded || !window.Razorpay) {
        toast.error('Unable to load payment gateway. Please check your connection.');
        return;
      }

      // Step 3: Open Razorpay checkout modal
      const rzp = new window.Razorpay({
        key: paymentData.key_id,
        amount: paymentData.amount,
        currency: paymentData.currency,
        name: storefront?.store_name || organization?.name || 'Carty Store',
        description: `Order #${paymentData.order_number}`,
        order_id: paymentData.razorpay_order_id,
        prefill: {
          name: order.shipping_address?.full_name || '',
          email: order.shipping_address?.email || '',
          contact: order.shipping_address?.phone || '',
        },
        theme: {
          color: storefront?.colors?.primary || '#4f46e5',
        },
        handler: async (response: RazorpaySuccessResponse) => {
          try {
            const verifyRes = await PaymentAPI.verify({
              order_id: paymentData.order_id,
              razorpay_order_id: response.razorpay_order_id,
              razorpay_payment_id: response.razorpay_payment_id,
              razorpay_signature: response.razorpay_signature,
              guest_token: token,
            });

            if (verifyRes.success) {
              toast.success('Payment verified successfully!');
            } else {
              toast.warning('Payment is being reviewed by the merchant.');
            }
            await fetchOrder();
          } catch {
            toast.error('Payment verification failed. Please refresh order status.');
            await fetchOrder();
          }
        },
        modal: {
          ondismiss: () => {
            toast.info('Payment window was dismissed.');
          },
        },
      });

      rzp.open();
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, 'Could not initiate payment.'));
    } finally {
      setRetryingPayment(false);
    }
  };

  if (loading) return <ConfirmationLoading />;

  if (errorCode || !order) {
    return <ConfirmationError errorCode={errorCode} errorMessage={errorMessage} orderNumber={orderNumber} onRetry={() => fetchOrder()} />;
  }

  const state = confirmationState(order);

  return (
    <div className="min-h-screen bg-neutral-50 py-8 sm:py-12 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto space-y-6">

        {/* ── Status Banner / Hero Card ── */}
        <ConfirmationHero
          order={order}
          state={state}
          retryingPayment={retryingPayment}
          onCompletePayment={handleCompletePayment}
          onCheckForUpdates={() => fetchOrder(true)}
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
