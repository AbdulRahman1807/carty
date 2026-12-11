import { useStorefront } from '../../contexts/useStorefront';
import { returnWindowDays as returnWindowFrom } from '../../lib/policies';
import { RotateCcw, Clock, AlertCircle, ArrowLeft, CheckCircle2, XCircle } from 'lucide-react';
import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';

export default function RefundPolicy() {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || 'Carty';
  const contact = storefront?.contact || {};
  const policies = storefront?.policies || {};
  const returnWindowDays = returnWindowFrom(policies);
  const offersCashOnDelivery = Boolean(policies.cash_on_delivery);

  return (
    <div className="min-h-screen bg-neutral-50 py-12 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto">
        {/* Navigation Breadcrumb */}
        <div className="mb-6">
          <Link
            to={ROUTES.HOME}
            className="inline-flex items-center gap-2 text-sm text-neutral-600 hover:text-primary-600 transition-colors font-medium"
          >
            <ArrowLeft className="w-4 h-4" /> Back to Store
          </Link>
        </div>

        {/* Header Banner */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-sm border border-neutral-200/80 mb-8">
          <div className="flex items-center gap-3 text-primary-600 mb-3">
            <div className="p-2.5 rounded-xl bg-primary-50 border border-primary-100">
              <RotateCcw className="w-6 h-6 text-primary-600" />
            </div>
            <span className="text-xs font-bold uppercase tracking-wider text-primary-600">Customer Safeguards</span>
          </div>
          <h1 className="text-3xl sm:text-4xl font-extrabold text-neutral-900 tracking-tight">
            Return, Cancellation & Refund Policy
          </h1>
          <p className="mt-3 text-sm text-neutral-500">
            Last Updated: October 24, 2026 · Pursuant to Consumer Protection (E-Commerce) Rules, 2020
          </p>
        </div>

        {/* Content Body */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-sm border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
          {/* Quick Summary Cards */}
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
            <div className="p-5 rounded-2xl bg-neutral-50 border border-neutral-200 text-center">
              <span className="text-2xl font-black text-primary-600 block">{returnWindowDays !== null ? `${returnWindowDays} Days` : 'None'}</span>
              <span className="text-xs font-bold text-neutral-900 mt-1 block">Return Window</span>
              <p className="text-[11px] text-neutral-500 mt-0.5">{returnWindowDays !== null ? 'From the date of physical delivery' : "This store doesn't accept returns"}</p>
            </div>
            <div className="p-5 rounded-2xl bg-neutral-50 border border-neutral-200 text-center">
              <span className="text-2xl font-black text-emerald-600 block">₹0</span>
              <span className="text-xs font-bold text-neutral-900 mt-1 block">Cancellation Fee</span>
              <p className="text-[11px] text-neutral-500 mt-0.5">Free cancellation prior to shipment</p>
            </div>
            <div className="p-5 rounded-2xl bg-neutral-50 border border-neutral-200 text-center">
              <span className="text-2xl font-black text-primary-600 block">5–7 Days</span>
              <span className="text-xs font-bold text-neutral-900 mt-1 block">Refund Timeline</span>
              <p className="text-[11px] text-neutral-500 mt-0.5">Directly to original payment method</p>
            </div>
          </div>

          {/* Section 1: Cancellation Policy */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              1. Order Cancellation Policy
            </h2>
            <p>
              In full compliance with Rule 6(4) of the Consumer Protection (E-Commerce) Rules, 2020, {storeName} does not levy any cancellation charges on consumers:
            </p>
            <div className="space-y-2 text-xs">
              <div className="flex items-start gap-2.5 p-3.5 bg-emerald-50/70 border border-emerald-200 rounded-xl">
                <CheckCircle2 className="w-4 h-4 text-emerald-600 shrink-0 mt-0.5" />
                <div>
                  <p className="font-bold text-emerald-950">When You Can Cancel:</p>
                  <p className="text-emerald-800">
                    You may cancel your order at any time while the order status is <strong>Pending</strong>, <strong>Confirmed</strong>, or <strong>Processing</strong>, prior to the order being marked as <em>Shipped</em>.
                  </p>
                </div>
              </div>
              <div className="flex items-start gap-2.5 p-3.5 bg-rose-50/70 border border-rose-200 rounded-xl">
                <XCircle className="w-4 h-4 text-rose-600 shrink-0 mt-0.5" />
                <div>
                  <p className="font-bold text-rose-950">When Cancellation is Unavailable:</p>
                  <p className="text-rose-800">
                    Once an order has been dispatched and marked as <em>Shipped</em> with tracking details, it cannot be cancelled in transit. You may instead initiate a return upon delivery.
                  </p>
                </div>
              </div>
            </div>
            <p className="text-xs text-neutral-600">
              When an order is cancelled, reserved inventory is instantly restored, any applied coupon code capacity is released, and if the order was paid, a full refund is immediately dispatched through our payment partner Razorpay.
            </p>
          </section>

          {/* Section 2: Return Policy */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Clock className="w-4 h-4 text-primary-600" />
              2. Return Policy & Eligibility
            </h2>
            <p>
              {returnWindowDays !== null ? (
                <>You have <strong>{returnWindowDays} calendar days</strong> from the date of confirmed delivery to request a return for eligible products.</>
              ) : (
                <>{storeName} doesn't accept returns of delivered orders.</>
              )}
            </p>
            <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-2 text-xs">
              <h3 className="font-bold text-neutral-900">Eligibility Criteria for Returns:</h3>
              <ul className="list-disc pl-5 space-y-1 text-neutral-600">
                <li>The item must be unused, unworn, unwashed, and in the same condition that you received it.</li>
                <li>The item must be in its original packaging with all brand tags, labels, and warranty seals intact.</li>
                <li>Proof of purchase (Order Number) must be provided through your customer profile.</li>
              </ul>
            </div>
          </section>

          {/* Section 3: Step-by-Step Return Workflow */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              3. Return & Refund Procedure
            </h2>
            <div className="grid grid-cols-1 md:grid-cols-4 gap-3 text-xs">
              <div className="p-3.5 rounded-xl bg-neutral-50 border border-neutral-200">
                <span className="w-6 h-6 rounded-full bg-primary-100 text-primary-700 font-bold flex items-center justify-center mb-2">1</span>
                <p className="font-bold text-neutral-900">Submit Request</p>
                <p className="text-neutral-500 mt-1">Go to your account &gt; Orders, click &quot;Request return&quot;, choose the items and tell us why.</p>
              </div>
              <div className="p-3.5 rounded-xl bg-neutral-50 border border-neutral-200">
                <span className="w-6 h-6 rounded-full bg-primary-100 text-primary-700 font-bold flex items-center justify-center mb-2">2</span>
                <p className="font-bold text-neutral-900">Review & Approval</p>
                <p className="text-neutral-500 mt-1">We review your request and email you our decision.</p>
              </div>
              <div className="p-3.5 rounded-xl bg-neutral-50 border border-neutral-200">
                <span className="w-6 h-6 rounded-full bg-primary-100 text-primary-700 font-bold flex items-center justify-center mb-2">3</span>
                <p className="font-bold text-neutral-900">Send It Back</p>
                <p className="text-neutral-500 mt-1">Once approved, pack the items and send them to the return address in our email.</p>
              </div>
              <div className="p-3.5 rounded-xl bg-neutral-50 border border-neutral-200">
                <span className="w-6 h-6 rounded-full bg-primary-100 text-primary-700 font-bold flex items-center justify-center mb-2">4</span>
                <p className="font-bold text-neutral-900">Refund Dispatched</p>
                <p className="text-neutral-500 mt-1">When the items arrive and are checked, we refund your original payment method; it can take 5–7 business days to reach you.</p>
              </div>
            </div>
          </section>

          {/* Section 4: Refund Mode and Timelines */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              4. Mode of Refund & Processing Timelines
            </h2>
            <p className="text-xs text-neutral-600">
              Refunds for orders paid online are initiated directly through <strong>Razorpay</strong> back to the original payment source:
            </p>
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 text-xs">
              <div className="p-3 rounded-xl bg-neutral-50 border border-neutral-200">
                <p className="font-bold text-neutral-900">UPI / Wallets</p>
                <p className="text-neutral-500">Credited within 24 to 48 hours of refund initiation.</p>
              </div>
              <div className="p-3 rounded-xl bg-neutral-50 border border-neutral-200">
                <p className="font-bold text-neutral-900">Debit / Credit Cards</p>
                <p className="text-neutral-500">Reflected in statement within 5 to 7 banking days.</p>
              </div>
              <div className="p-3 rounded-xl bg-neutral-50 border border-neutral-200">
                <p className="font-bold text-neutral-900">Netbanking</p>
                <p className="text-neutral-500">Credited to source account within 3 to 5 banking days.</p>
              </div>
            </div>
            {offersCashOnDelivery && (
              <p className="text-xs text-neutral-600">
                <strong>Orders paid in cash on delivery</strong> can't be refunded online. Once your return is received, we
                refund you by UPI or bank transfer and email you the transfer reference. An order the courier couldn't deliver
                is cancelled with nothing to pay.
              </p>
            )}
          </section>

          {/* Contact Support */}
          <div className="flex items-start gap-3 p-4 bg-neutral-50 rounded-2xl text-xs text-neutral-600 border border-neutral-200">
            <AlertCircle className="w-5 h-5 text-neutral-500 shrink-0 mt-0.5" />
            <p>
              Need help with a return or refund? Contact customer care at <strong>{contact.email || '[Configured Support Email]'}</strong> or call <strong>{contact.phone || '[Configured Customer Helpline]'}</strong>.
            </p>
          </div>
        </div>
      </div>
    </div>
  );
}
