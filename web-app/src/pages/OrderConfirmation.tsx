import { useEffect, useState, useCallback } from 'react';
import { useParams, useLocation, Link } from 'react-router';
import {
  CheckCircle2, Clock, AlertTriangle, AlertCircle, Package, Truck,
  MapPin, Phone, Mail, ArrowRight, RefreshCw, Copy, Check, ShoppingBag,
  CreditCard, FileText, Lock, ChevronRight, Undo2
} from 'lucide-react';
import { ROUTES, getProductRoute } from '../config/routes.constants';
import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import { useCart } from '../contexts/useCart';
import { orderService } from '../services/orderService';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import Badge from '../components/ui/Badge';
import Button from '../components/ui/Button';
import ErrorState from '../components/ui/ErrorState';
import { Skeleton } from '../components/ui/Skeleton';
import { toast } from 'react-toastify/unstyled';
import { includedGstNote, isTaxInclusive } from '../utils/tax';
import { firstImage, ImageLike, thumbnailUrl } from '../utils/images';
import { formatMoney, toPaise, type Money } from '../lib/money';
import type { RazorpaySuccessResponse } from '../types/razorpay';
import type { ApiError } from '../api/apiService';
import { apiErrorMessage } from '../utils/apiError';
import { saveBlob } from '../utils/download';
import ReturnRequestModal from '../components/orders/ReturnRequestModal';
import OrderReturnSummary from '../components/orders/OrderReturnSummary';
import type { OrderReturn, ReturnOptions } from '../api/returns';
import { isStoreTeam } from '../utils/roles';

export interface OrderItem {
  id: number;
  product_id: number;
  product_variant_id?: number | null;
  product_name: string;
  price: string | number;
  quantity: number;
  total: string | number;
  product?: {
    id: number;
    /** The product's page address (/products/<slug>). */
    slug?: string;
    title: string;
    images?: ImageLike[];
    price?: number;
  };
}

export interface OrderShippingAddress {
  full_name?: string;
  email?: string;
  phone?: string;
  address?: string;
  city?: string;
  state?: string;
  zip_code?: string;
}

export interface OrderDetail {
  id: number;
  order_number: string;
  status: string;
  payment_status: string;
  payment_method?: 'online' | 'cash_on_delivery';
  /** What the courier collects at the door (zero unless an unpaid cash-on-delivery order). */
  amount_due_on_delivery?: Money;
  subtotal: number | string;
  discount: number | string;
  tax: number | string;
  shipping_fee: number | string;
  total: number | string;
  pricing_details?: unknown;
  invoice_number?: string | null;
  /** GST credit notes against the invoice (refunds, or an order returned undelivered). */
  credit_notes?: { id: number; credit_note_number: string; issued_at: string; amount: Money }[];
  coupon_code?: string;
  carrier_name?: string;
  tracking_number?: string;
  tracking_url?: string;
  shipped_at?: string;
  delivered_at?: string;
  cancelled_at?: string;
  cancellation_reason?: string;
  created_at: string;
  /** An unpaid online order's reservation ends at expires_at; is_expired once it has. */
  expires_at?: string | null;
  is_expired?: boolean;
  shipping_address?: OrderShippingAddress;
  order_items: OrderItem[];
  /** Whether (and what) the customer can still return. */
  return_options?: ReturnOptions;
  order_returns?: OrderReturn[];
}

export default function OrderConfirmation() {
  const { orderNumber } = useParams<{ orderNumber: string }>();
  const location = useLocation();
  const { isAuthenticated, user } = useAuth();
  const [returnOpen, setReturnOpen] = useState(false);
  const { config: storefront, organization } = useStorefront();

  const [order, setOrder] = useState<OrderDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [retryingPayment, setRetryingPayment] = useState(false);
  const [copied, setCopied] = useState(false);
  // Which document is downloading: "invoice", or a credit note's id.
  const [downloading, setDownloading] = useState<'invoice' | number | null>(null);
  const [errorCode, setErrorCode] = useState<number | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  // Retrieve guest token from location state (memory) or scoped sessionStorage (tab-scoped)
  const getGuestToken = useCallback((): string | undefined => {
    // Only accept location.state token if it explicitly matches this orderNumber
    if (location.state?.guestToken && (!location.state?.orderNumber || location.state.orderNumber === orderNumber)) {
      return location.state.guestToken;
    }

    if (typeof window !== 'undefined' && orderNumber) {
      try {
        // Strictly scoped to this exact orderNumber
        return sessionStorage.getItem(`guest_order_token_${orderNumber}`) || undefined;
      } catch {
        return undefined;
      }
    }
    return undefined;
  }, [location.state, orderNumber]);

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

  const fetchOrder = useCallback(async (isPolling = false) => {
    if (!orderNumber) {
      setErrorCode(404);
      setErrorMessage('Order number is required.');
      setLoading(false);
      return;
    }

    if (!isPolling) setLoading(true);
    setErrorMessage(null);
    setErrorCode(null);

    const token = getGuestToken();

    try {
      const response = await orderService.getOrder<OrderDetail>(orderNumber, token);
      const orderData = response.data;
      if (response.success && orderData) {
        setOrder(orderData);

        // Store token in tab-scoped sessionStorage for page refresh resilience
        if (token && typeof window !== 'undefined') {
          try {
            sessionStorage.setItem(`guest_order_token_${orderData.order_number}`, token);
          } catch {
            // Ignore storage restrictions
          }
        }
      } else {
        setErrorCode(response.status || 400);
        setErrorMessage(response.message || 'Unable to retrieve order details.');
      }
    } catch (err: unknown) {
      setErrorCode((err as Partial<ApiError> | null)?.status || 500);
      setErrorMessage(apiErrorMessage(err, 'Failed to load order.'));
    } finally {
      if (!isPolling) setLoading(false);
    }
  }, [orderNumber, getGuestToken]);

  useEffect(() => {
    fetchOrder();
  }, [fetchOrder]);

  // Once this order is paid (at checkout, by retrying from this receipt, or after the bank
  // confirms), the items it bought leave the cart. Guarded per order number, so re-opening an
  // old receipt never removes items the customer has added again since.
  const { removePurchasedItems } = useCart();
  // A cash-on-delivery order is confirmed (and its items taken from the cart) when it is placed.
  const paidOrderNumber =
    order && (order.payment_status === 'paid' || (order.payment_method === 'cash_on_delivery' && order.status !== 'cancelled'))
      ? order.order_number
      : null;
  useEffect(() => {
    if (!paidOrderNumber || !order) return;
    void removePurchasedItems(
      paidOrderNumber,
      (order.order_items || []).map((item) => ({ product_variant_id: item.product_variant_id ?? null, quantity: item.quantity }))
    );
    // Runs once per paid order number; `order` is read only for its items.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [paidOrderNumber, removePurchasedItems]);

  const copyOrderNumber = () => {
    if (!order?.order_number) return;
    navigator.clipboard.writeText(order.order_number);
    setCopied(true);
    toast.success('Order number copied to clipboard');
    setTimeout(() => setCopied(false), 2000);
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

  const getStatusBadge = (status: string) => {
    switch (status?.toLowerCase()) {
      case 'confirmed':
        return <Badge variant="success" withDot>Confirmed</Badge>;
      case 'processing':
        return <Badge variant="primary" withDot>Processing</Badge>;
      case 'shipped':
        return <Badge variant="secondary" withDot>Shipped</Badge>;
      case 'delivered':
        return <Badge variant="success" withDot>Delivered</Badge>;
      case 'cancelled':
        return <Badge variant="error" withDot>Cancelled</Badge>;
      case 'payment_requires_review':
        return <Badge variant="warning" withDot>Payment Review</Badge>;
      case 'pending':
      default:
        return <Badge variant="warning" withDot>Pending</Badge>;
    }
  };

  const getPaymentStatusBadge = (paymentStatus: string) => {
    switch (paymentStatus?.toLowerCase()) {
      case 'paid':
        return <Badge variant="success" withDot>Paid</Badge>;
      case 'refunded':
        return <Badge variant="neutral" withDot>Refunded</Badge>;
      case 'partially_refunded':
        return <Badge variant="warning" withDot>Partially Refunded</Badge>;
      case 'unpaid':
      default:
        return <Badge variant="error" withDot>Unpaid</Badge>;
    }
  };

  const formatPrice = (val: Money | undefined) => formatMoney(val, { showPaise: true });

  const getItemImage = (item: OrderItem) => thumbnailUrl(firstImage(item.product?.images)) ?? null;

  // ── Render Loading State ──
  if (loading) {
    return (
      <div className="min-h-screen bg-neutral-50 py-10 px-4 sm:px-6 lg:px-8">
        <div className="max-w-4xl mx-auto space-y-6">
          <div className="bg-white rounded-2xl p-8 border border-neutral-200/80 shadow-sm space-y-4">
            <Skeleton className="h-8 w-48 mx-auto rounded-lg" />
            <Skeleton className="h-5 w-64 mx-auto rounded-md" />
            <div className="flex justify-center gap-3 pt-2">
              <Skeleton className="h-6 w-24 rounded-full" />
              <Skeleton className="h-6 w-20 rounded-full" />
            </div>
          </div>
          <div className="bg-white rounded-2xl p-6 border border-neutral-200/80 shadow-sm space-y-4">
            <Skeleton className="h-6 w-32 rounded-md" />
            <div className="space-y-3">
              <Skeleton className="h-16 w-full rounded-xl" />
              <Skeleton className="h-16 w-full rounded-xl" />
            </div>
          </div>
        </div>
      </div>
    );
  }

  // ── Render Error State ──
  if (errorCode || !order) {
    if (errorCode === 401) {
      return (
        <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl p-8 max-w-md w-full border border-neutral-200 shadow-sm text-center">
            <div className="w-14 h-14 bg-amber-50 text-amber-600 rounded-2xl flex items-center justify-center mx-auto mb-4">
              <Lock className="w-7 h-7" />
            </div>
            <h2 className="text-xl font-bold text-neutral-900 font-['Outfit'] mb-2">Order Access Restricted</h2>
            <p className="text-sm text-neutral-600 leading-relaxed mb-6">
              To see a guest order in this browser, look it up with its order number and the email or phone you used.
              If you placed this order under an account, please log in to access it.
            </p>
            <div className="space-y-2.5">
              <Link to={`${ROUTES.TRACK_ORDER}${orderNumber ? `?order=${encodeURIComponent(orderNumber)}` : ''}`} className="block w-full">
                <Button variant="primary" size="md" className="w-full">
                  Look up my order
                </Button>
              </Link>
              <Link to={ROUTES.LOGIN} className="block w-full">
                <Button variant="outline" size="md" className="w-full">
                  Log In to View Orders
                </Button>
              </Link>
              <Link to={ROUTES.HOME} className="block w-full">
                <Button variant="outline" size="md" className="w-full">
                  Return to Storefront
                </Button>
              </Link>
            </div>
          </div>
        </div>
      );
    }

    if (errorCode === 403) {
      return (
        <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
          <ErrorState
            title="Access Denied"
            message="You do not have permission to view this order. Please ensure you are logged into the correct customer account."
            action={
              <Link to={ROUTES.HOME}>
                <Button variant="primary" size="md">Return to Home</Button>
              </Link>
            }
          />
        </div>
      );
    }

    return (
      <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
        <ErrorState
          title="Order Not Found"
          message={errorMessage || 'We could not locate the requested order.'}
          onRetry={() => fetchOrder()}
          retryLabel="Retry"
          action={
            <Link to={ROUTES.PRODUCTS}>
              <Button variant="outline" size="md">Browse Products</Button>
            </Link>
          }
        />
      </div>
    );
  }

  const isPaid = order.payment_status === 'paid';
  const isCancelled = order.status === 'cancelled';
  const isCashOnDelivery = order.payment_method === 'cash_on_delivery';
  // Confirmed and waiting for the courier to collect the total.
  const awaitingCashOnDelivery = isCashOnDelivery && order.payment_status === 'unpaid' && !isCancelled;
  // An online order still waiting for its payment.
  const isUnpaid = order.payment_status === 'unpaid' && !isCashOnDelivery;
  const isRequiresReview = order.status === 'payment_requires_review';
  // Until when an unpaid online order holds its items (it is cancelled after that).
  const holdUntil = isUnpaid && order.expires_at
    ? new Date(order.expires_at).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' })
    : null;

  return (
    <div className="min-h-screen bg-neutral-50 py-8 sm:py-12 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto space-y-6">

        {/* ── Status Banner / Hero Card ── */}
        <div className="bg-white rounded-3xl p-6 sm:p-10 border border-neutral-200/80 shadow-sm text-center relative overflow-hidden">
          {/* Subtle background decoration */}
          <div className="absolute -top-20 -right-20 w-60 h-60 bg-primary-100/40 rounded-full blur-3xl pointer-events-none" />
          <div className="absolute -bottom-20 -left-20 w-60 h-60 bg-emerald-100/40 rounded-full blur-3xl pointer-events-none" />

          {/* Icon Badge */}
          <div className="inline-flex items-center justify-center mb-4">
            {isPaid || awaitingCashOnDelivery ? (
              <div className="w-16 h-16 sm:w-20 sm:h-20 bg-emerald-50 text-emerald-600 rounded-3xl flex items-center justify-center ring-8 ring-emerald-50/60 shadow-sm animate-in zoom-in-90 duration-300">
                <CheckCircle2 className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
              </div>
            ) : isCancelled ? (
              <div className="w-16 h-16 sm:w-20 sm:h-20 bg-rose-50 text-rose-600 rounded-3xl flex items-center justify-center ring-8 ring-rose-50/60 shadow-sm">
                <AlertCircle className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
              </div>
            ) : isRequiresReview ? (
              <div className="w-16 h-16 sm:w-20 sm:h-20 bg-amber-50 text-amber-600 rounded-3xl flex items-center justify-center ring-8 ring-amber-50/60 shadow-sm">
                <AlertTriangle className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
              </div>
            ) : (
              <div className="w-16 h-16 sm:w-20 sm:h-20 bg-amber-50 text-amber-600 rounded-3xl flex items-center justify-center ring-8 ring-amber-50/60 shadow-sm">
                <Clock className="w-9 h-9 sm:w-11 sm:h-11 stroke-[2]" />
              </div>
            )}
          </div>

          <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 font-['Outfit'] tracking-tight mb-2">
            {isPaid || awaitingCashOnDelivery
              ? 'Thank You! Order Confirmed'
              : isCancelled
              ? 'Order Cancelled'
              : isRequiresReview
              ? 'Payment Under Review'
              : 'Awaiting Payment'}
          </h1>

          <p className="text-sm sm:text-base text-neutral-600 max-w-lg mx-auto mb-6">
            {awaitingCashOnDelivery
              ? `We are preparing your shipment. Please keep ${formatPrice(order.amount_due_on_delivery ?? order.total)} ready to pay the courier in cash when it arrives.`
              : isPaid
              ? 'Your payment was successfully received and verified. We are preparing your shipment.'
              : isCancelled
              ? 'This order has been cancelled and inventory released.'
              : isRequiresReview
              ? 'Your payment has been recorded and is currently being verified by our operations team.'
              : `Your order isn't placed until it's paid.${holdUntil ? ` We're holding your items until ${holdUntil}; after that the order is cancelled.` : ''}`}
          </p>

          {/* Order Reference Pill */}
          <div className="inline-flex flex-wrap items-center justify-center gap-2 sm:gap-3 bg-neutral-100/80 px-4 py-2.5 rounded-2xl border border-neutral-200">
            <span className="text-xs font-semibold text-neutral-500 uppercase tracking-wider">Order Reference:</span>
            <span className="font-mono font-bold text-sm sm:text-base text-neutral-900">{order.order_number}</span>
            <button
              type="button"
              onClick={copyOrderNumber}
              title="Copy Order Number"
              className="p-1 hover:bg-white rounded-lg text-neutral-500 hover:text-neutral-800 transition-colors"
            >
              {copied ? <Check className="w-4 h-4 text-emerald-600" /> : <Copy className="w-4 h-4" />}
            </button>
          </div>
          {order.invoice_number && (
            <p className="mt-2 text-xs text-neutral-500">
              Tax invoice: <span className="font-mono font-semibold text-neutral-700">{order.invoice_number}</span>
            </p>
          )}

          {/* Badges Row */}
          <div className="flex flex-wrap items-center justify-center gap-2 mt-4">
            <div className="flex items-center gap-1.5 text-xs text-neutral-500">
              <span>Fulfillment:</span>
              {getStatusBadge(order.status)}
            </div>
            <div className="w-1 h-1 rounded-full bg-neutral-300 hidden sm:block" />
            <div className="flex items-center gap-1.5 text-xs text-neutral-500">
              <span>Payment:</span>
              {awaitingCashOnDelivery ? <Badge variant="secondary" withDot>Cash on delivery</Badge> : getPaymentStatusBadge(order.payment_status)}
            </div>
            <div className="w-1 h-1 rounded-full bg-neutral-300 hidden sm:block" />
            <div className="text-xs text-neutral-500">
              {new Date(order.created_at).toLocaleDateString('en-IN', {
                day: 'numeric',
                month: 'short',
                year: 'numeric',
                hour: '2-digit',
                minute: '2-digit',
              })}
            </div>
          </div>

          {/* Action Row for Unpaid / Actionable Order */}
          {(() => {
            const isExpired = Boolean(
              order.is_expired ||
              (order.expires_at && new Date(order.expires_at) <= new Date())
            );
            if (isUnpaid && isExpired) {
              return (
                <div className="mt-6 pt-6 border-t border-neutral-100 flex flex-col items-center justify-center text-center">
                  <span className="inline-flex items-center text-xs font-semibold text-amber-700 bg-amber-50 border border-amber-200 px-3 py-1.5 rounded-xl">
                    Order reservation has expired and inventory has been released.
                  </span>
                </div>
              );
            }
            if (isUnpaid && !isCancelled) {
              return (
                <div className="mt-6 pt-6 border-t border-neutral-100 flex flex-wrap items-center justify-center gap-3">
                  <Button
                    variant="primary"
                    size="md"
                    onClick={handleCompletePayment}
                    disabled={retryingPayment}
                    leftIcon={<CreditCard className="w-4 h-4" />}
                  >
                    {retryingPayment ? 'Launching Payment Gateway…' : 'Complete Payment Now'}
                  </Button>
                  <Button
                    variant="outline"
                    size="md"
                    onClick={() => fetchOrder(true)}
                    leftIcon={<RefreshCw className="w-4 h-4" />}
                  >
                    Check for Updates
                  </Button>
                </div>
              );
            }
            return null;
          })()}
        </div>

        {/* ── Main Content Grid ── */}
        <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">

          {/* Left Column: Itemized Products & Financial Breakdown (2 Cols) */}
          <div className="lg:col-span-2 space-y-6">

            {/* Itemized Order Items */}
            <div className="bg-white rounded-3xl p-6 sm:p-8 border border-neutral-200/80 shadow-sm space-y-5">
              <div className="flex items-center justify-between border-b border-neutral-100 pb-4">
                <div className="flex items-center gap-2">
                  <Package className="w-5 h-5 text-primary-600" />
                  <h2 className="text-lg font-bold text-neutral-900 font-['Outfit']">Purchased Items</h2>
                </div>
                <span className="text-xs font-semibold text-neutral-500">
                  {order.order_items?.length || 0} {order.order_items?.length === 1 ? 'item' : 'items'}
                </span>
              </div>

              <div className="divide-y divide-neutral-100">
                {order.order_items?.map((item) => {
                  const itemImg = getItemImage(item);
                  return (
                    <div key={item.id} className="py-4 first:pt-0 last:pb-0 flex items-center justify-between gap-4">
                      <div className="flex items-center gap-4 min-w-0">
                        {itemImg ? (
                          <img
                            src={itemImg}
                            alt={item.product_name}
                            loading="lazy"
                            decoding="async"
                            className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl object-cover border border-neutral-200/70 shrink-0 bg-neutral-100"
                          />
                        ) : (
                          <div className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl bg-neutral-100 text-neutral-400 flex items-center justify-center shrink-0 border border-neutral-200">
                            <ShoppingBag className="w-6 h-6" />
                          </div>
                        )}
                        <div className="min-w-0">
                          <p className="text-sm sm:text-base font-semibold text-neutral-900 truncate">
                            {item.product_name}
                          </p>
                          <p className="text-xs text-neutral-500 mt-0.5">
                            Qty: <span className="font-semibold text-neutral-700">{item.quantity}</span> × {formatPrice(item.price)}
                          </p>
                          {order.delivered_at && item.product?.slug && isAuthenticated && (
                            <Link to={`${getProductRoute(item.product.slug)}#reviews`} className="mt-1 inline-block text-xs font-semibold text-indigo-600 hover:underline">
                              Write a review
                            </Link>
                          )}
                        </div>
                      </div>
                      <div className="text-right shrink-0">
                        <span className="text-sm sm:text-base font-bold text-neutral-900">
                          {formatPrice(item.total)}
                        </span>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>

            <OrderReturnSummary returns={order.order_returns || []} />

            {/* Financial Breakdown */}
            <div className="bg-white rounded-3xl p-6 sm:p-8 border border-neutral-200/80 shadow-sm space-y-4">
              <h2 className="text-lg font-bold text-neutral-900 font-['Outfit'] border-b border-neutral-100 pb-3">
                Payment Breakdown
              </h2>

              <div className="space-y-2.5 text-sm">
                <div className="flex justify-between text-neutral-600">
                  <span>Subtotal</span>
                  <span className="font-medium text-neutral-900">{formatPrice(order.subtotal)}</span>
                </div>

                {toPaise(order.discount) > 0 && (
                  <div className="flex justify-between text-emerald-600 font-medium">
                    <span>Discount {order.coupon_code ? `(${order.coupon_code})` : ''}</span>
                    <span>-{formatPrice(order.discount)}</span>
                  </div>
                )}

                {!isTaxInclusive(order) && (
                  <div className="flex justify-between text-neutral-600">
                    <span>GST</span>
                    <span className="font-medium text-neutral-900">{formatPrice(order.tax)}</span>
                  </div>
                )}

                <div className="flex justify-between text-neutral-600">
                  <span>Shipping & Delivery</span>
                  <span className="font-medium text-neutral-900">
                    {toPaise(order.shipping_fee) === 0 ? (
                      <span className="text-emerald-600 font-bold uppercase text-xs">Free Shipping</span>
                    ) : (
                      formatPrice(order.shipping_fee)
                    )}
                  </span>
                </div>

                <div className="pt-3 border-t border-neutral-200 flex justify-between items-baseline">
                  <span className="text-base font-bold text-neutral-900 font-['Outfit']">
                    {awaitingCashOnDelivery ? 'To pay on delivery' : isCashOnDelivery ? 'Total (cash on delivery)' : 'Total Paid / Payable'}
                  </span>
                  <span className="text-xl sm:text-2xl font-extrabold text-neutral-900 font-['Outfit']">
                    {formatPrice(order.total)}
                  </span>
                </div>
                {toPaise(order.tax) > 0 && isTaxInclusive(order) && (
                  <p className="-mt-1 text-right text-xs text-neutral-500">{includedGstNote(order.tax)}</p>
                )}
              </div>
            </div>

          </div>

          {/* Right Column: Shipping & Delivery Info (1 Col) */}
          <div className="space-y-6">

            {/* Shipping Address Card */}
            <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-4">
              <div className="flex items-center gap-2 border-b border-neutral-100 pb-3">
                <Truck className="w-5 h-5 text-primary-600" />
                <h2 className="text-base font-bold text-neutral-900 font-['Outfit']">Shipping Address</h2>
              </div>

              {order.shipping_address ? (
                <div className="space-y-2 text-sm text-neutral-600">
                  <p className="font-semibold text-neutral-900">
                    {order.shipping_address.full_name || 'Customer'}
                  </p>
                  <p className="leading-relaxed">
                    {order.shipping_address.address}
                  </p>
                  <p>
                    {[order.shipping_address.city, order.shipping_address.state, order.shipping_address.zip_code]
                      .filter(Boolean)
                      .join(', ')}
                  </p>
                  {order.shipping_address.phone && (
                    <p className="flex items-center gap-2 text-xs pt-2 border-t border-neutral-100 text-neutral-500">
                      <Phone className="w-3.5 h-3.5 text-neutral-400" />
                      <span>{order.shipping_address.phone}</span>
                    </p>
                  )}
                  {order.shipping_address.email && (
                    <p className="flex items-center gap-2 text-xs text-neutral-500">
                      <Mail className="w-3.5 h-3.5 text-neutral-400" />
                      <span>{order.shipping_address.email}</span>
                    </p>
                  )}
                </div>
              ) : (
                <p className="text-sm text-neutral-500 italic">No delivery address provided.</p>
              )}
            </div>

            {/* Tracking Card (if shipped) */}
            {(order.carrier_name || order.tracking_number) && (
              <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-3">
                <div className="flex items-center gap-2 border-b border-neutral-100 pb-3">
                  <MapPin className="w-5 h-5 text-primary-600" />
                  <h2 className="text-base font-bold text-neutral-900 font-['Outfit']">Shipment Tracking</h2>
                </div>
                <div className="space-y-1 text-sm">
                  {order.carrier_name && (
                    <p className="text-neutral-600">Carrier: <span className="font-semibold text-neutral-900">{order.carrier_name}</span></p>
                  )}
                  {order.tracking_number && (
                    <p className="text-neutral-600 font-mono text-xs">Tracking: <span className="font-semibold text-neutral-900">{order.tracking_number}</span></p>
                  )}
                  {order.tracking_url && (
                    <a
                      href={order.tracking_url}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="inline-flex items-center gap-1 text-primary-600 hover:text-primary-700 text-xs font-semibold mt-2"
                    >
                      Track Package <ArrowRight className="w-3.5 h-3.5" />
                    </a>
                  )}
                </div>
              </div>
            )}

            {/* Next Steps & Support Actions */}
            <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-3">
              <h2 className="text-base font-bold text-neutral-900 font-['Outfit'] mb-3">Next Steps</h2>
              <div className="space-y-2">
                <Link to={ROUTES.PRODUCTS} className="block w-full">
                  <Button variant="primary" size="md" className="w-full" leftIcon={<ShoppingBag className="w-4 h-4" />}>
                    Continue Shopping
                  </Button>
                </Link>

                {/* The delivered email sends customers here to return items. */}
                {isAuthenticated && !isStoreTeam(user) && order.return_options?.eligible && (
                  <Button
                    variant="outline"
                    size="md"
                    onClick={() => setReturnOpen(true)}
                    className="w-full"
                    leftIcon={<Undo2 className="w-4 h-4" />}
                  >
                    Request return
                  </Button>
                )}

                {isAuthenticated && (
                  <Link to={ROUTES.ORDERS} className="block w-full">
                    <Button variant="outline" size="md" className="w-full" rightIcon={<ChevronRight className="w-4 h-4" />}>
                      View Order History
                    </Button>
                  </Link>
                )}

                {order.invoice_number && (
                  <Button
                    variant="outline"
                    size="md"
                    onClick={() => downloadDocument('invoice')}
                    isLoading={downloading === 'invoice'}
                    disabled={downloading !== null}
                    className="w-full"
                    leftIcon={<FileText className="w-4 h-4" />}
                  >
                    Download tax invoice
                  </Button>
                )}
                {!order.invoice_number && !isCancelled && (
                  <p className="text-xs text-neutral-500 text-center">
                    {isCashOnDelivery
                      ? 'Your tax invoice is issued when the order ships.'
                      : 'Your tax invoice is issued once the order is paid.'}
                  </p>
                )}
                {(order.credit_notes ?? []).map((note) => (
                  <Button
                    key={note.id}
                    variant="outline"
                    size="md"
                    onClick={() => downloadDocument(note.id)}
                    isLoading={downloading === note.id}
                    disabled={downloading !== null}
                    className="w-full"
                    leftIcon={<FileText className="w-4 h-4" />}
                  >
                    Credit note {note.credit_note_number} ({formatMoney(note.amount, { showPaise: true })})
                  </Button>
                ))}
              </div>
            </div>

          </div>
        </div>

      </div>

      {returnOpen && order.return_options && (
        <ReturnRequestModal
          isOpen
          order={{ ...order, return_options: order.return_options }}
          onClose={() => setReturnOpen(false)}
          onRequested={() => fetchOrder()}
        />
      )}
    </div>
  );
}
