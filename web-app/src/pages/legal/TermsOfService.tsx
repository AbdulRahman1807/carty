import { useStorefront } from '../../contexts/useStorefront';
import { returnWindowDays as returnWindowFrom } from '../../lib/policies';
import { FileText, Shield, AlertCircle, ArrowLeft } from 'lucide-react';
import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';

export default function TermsOfService() {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || 'Carty';
  const contact = storefront?.contact || {};
  const legal = storefront?.legal || {};
  const policies = storefront?.policies || {};
  const returnWindowDays = returnWindowFrom(policies);

  const isLegalConfigured = Boolean(storefront?.legal_disclosures_configured);
  const legalEntityName = legal.legal_entity_name || storeName;
  const registeredAddress = legal.registered_address || contact.address;
  const supportEmail = legal.customer_support_email || contact.email;
  const supportPhone = legal.customer_support_phone || contact.phone;
  const grievance = legal.grievance_officer || {};

  const formatEntityStructure = (structure?: string | null) => {
    switch (structure) {
      case 'private_limited_company':
        return 'Private Limited Company (incorporated under Companies Act, 2013)';
      case 'public_limited_company':
        return 'Public Limited Company (incorporated under Companies Act, 2013)';
      case 'limited_liability_partnership':
        return 'Limited Liability Partnership (LLP registered under LLP Act, 2008)';
      case 'partnership':
        return 'Partnership Firm (registered under Indian Partnership Act, 1932)';
      case 'sole_proprietorship':
        return 'Sole Proprietorship';
      default:
        return structure ? structure.replace(/_/g, ' ') : 'Sole Proprietorship';
    }
  };

  const getRegistrationLabel = (structure?: string | null) => {
    switch (structure) {
      case 'private_limited_company':
      case 'public_limited_company':
        return 'Corporate Identification Number (CIN)';
      case 'limited_liability_partnership':
        return 'LLP Identification Number (LLPIN)';
      default:
        return 'Business Registration / Udyam MSME Identifier';
    }
  };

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
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-xs border border-neutral-200/80 mb-8">
          <div className="flex items-center gap-3 text-primary-600 mb-3">
            <div className="p-2.5 rounded-xl bg-primary-50 border border-primary-100">
              <FileText className="w-6 h-6 text-primary-600" />
            </div>
            <span className="text-xs font-bold uppercase tracking-wider text-primary-600">Legal Agreement</span>
          </div>
          <h1 className="text-3xl sm:text-4xl font-extrabold text-neutral-900 tracking-tight">
            Terms of Service
          </h1>
          <p className="mt-3 text-sm text-neutral-500">
            Last Updated: December 17, 2026 · Effective for all users and customers of {storeName}
          </p>
        </div>

        {/* Content Body */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-xs border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
          {/* Statutory Identification Notice */}
          <section className="bg-neutral-50 rounded-2xl p-6 border border-neutral-200/80">
            <h2 className="text-base font-bold text-neutral-900 mb-3 flex items-center gap-2">
              <Shield className="w-4 h-4 text-primary-600" />
              1. Platform Operator & Consumer Protection Disclosure
            </h2>
            <p className="mb-3">
              These Terms of Service (&quot;Terms&quot;) govern your access to and use of the e-commerce storefront operated under the brand name <strong>{storeName}</strong>.
            </p>

            {!isLegalConfigured && (
              <div className="mb-4 p-3.5 rounded-xl bg-amber-50 border border-amber-200 text-amber-900 text-xs flex items-start gap-2.5">
                <AlertCircle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
                <div>
                  <p className="font-semibold text-amber-950">Statutory Merchant Disclosures Notice</p>
                  <p className="mt-0.5 text-amber-800">
                    This storefront is currently operating under platform default policies. Specific merchant entity registration and statutory identifiers are pending configuration by store administration in Storefront Settings.
                  </p>
                </div>
              </div>
            )}

            <div className="mt-3 text-xs text-neutral-600 space-y-2 bg-white p-4 sm:p-5 rounded-xl border border-neutral-200">
              <p>
                <strong>Operating Entity:</strong> {legalEntityName} ({formatEntityStructure(legal.entity_structure)})
              </p>
              <p>
                <strong>{getRegistrationLabel(legal.entity_structure)}:</strong>{' '}
                {legal.registration_number
                  ? legal.registration_number
                  : legal.entity_structure === 'sole_proprietorship'
                  ? 'Unregistered Sole Proprietorship'
                  : 'Pending verification in Storefront Settings'}
              </p>
              <p>
                <strong>GST Identification Number (GSTIN):</strong>{' '}
                {legal.gstin
                  ? legal.gstin
                  : legal.gst_exempt
                  ? 'Exempt from registration pursuant to Section 22/24 of Central Goods and Services Tax Act, 2017'
                  : 'Pending statutory GSTIN configuration'}
              </p>
              <p>
                <strong>E-Commerce Model:</strong> Direct storefront fulfillment. Applicable provisions of the Consumer Protection (E-Commerce) Rules, 2020 govern order processing, cancellations, and returns.
              </p>
              <p>
                <strong>Registered Office Address:</strong> {registeredAddress || 'Pending merchant configuration'}
              </p>
              <p>
                <strong>Customer Support Email:</strong> {supportEmail || '[Configured Support Email]'}
              </p>
              <p>
                <strong>Customer Support Telephone:</strong> {supportPhone || 'Available via Customer Support Email'}
              </p>
              <p>
                <strong>Governing Jurisdiction:</strong> Republic of India (subject to Consumer Protection Act, 2019 and applicable e-commerce regulations)
              </p>
            </div>
          </section>

          {/* User Account & Registration */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              2. Eligibility, Account Registration & Security
            </h2>
            <p>
              By accessing {storeName} or registering an account, you represent that you are at least 18 years of age or accessing under the supervision of a parent or legal guardian.
            </p>
            <ul className="list-disc pl-5 space-y-1.5 text-xs text-neutral-600">
              <li>You are responsible for maintaining the confidentiality of your login credentials and password.</li>
              <li>You agree to notify {storeName} immediately upon becoming aware of any unauthorized access to your account.</li>
              <li>You may request deletion and anonymization of your account at any time through your Profile settings.</li>
            </ul>
          </section>

          {/* Pricing, Tax, and Orders */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              3. Product Offerings, Pricing & Taxes
            </h2>
            <p>
              {policies.prices_include_tax === false
                ? 'All product prices are quoted in Indian Rupees (INR) and are exclusive of Goods and Services Tax (GST), which is added at checkout at the rate applicable to each product. The GST on your order is shown at checkout and on your tax invoice.'
                : 'All product prices are quoted in Indian Rupees (INR) and are inclusive of applicable Goods and Services Tax (GST) at the rate applicable to each product. The GST contained in your order is shown at checkout and on your tax invoice.'}
            </p>
            <ul className="list-disc pl-5 space-y-1.5 text-xs text-neutral-600">
              <li>{storeName} reserves the right to correct typographical pricing errors before order confirmation.</li>
              <li>Final payable amounts—including applicable item prices, shipping charges, and taxes—are locked and verified authoritatively on the server upon order creation.</li>
              <li>Product availability and inventory quantities are reserved upon checkout and subject to payment completion within the reservation window (30 minutes).</li>
            </ul>
          </section>

          {/* Payment Terms */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              4. Payment Methods & Processing
            </h2>
            <p>
              Online payments on {storeName} are securely processed through our Reserve Bank of India (RBI)-authorized payment partner, <strong>Razorpay</strong>.
            </p>
            <p className="text-xs text-neutral-600">
              We support Unified Payments Interface (UPI), Credit/Debit Cards (Visa, MasterCard, RuPay), and Netbanking. Your payment card information is transmitted directly to the PCI-DSS compliant gateway and is never stored on our application servers.
            </p>
          </section>

          {/* Order Cancellation & Returns */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              5. Order Cancellation, Returns & Refunds
            </h2>
            <p>
              In accordance with Rule 6 of the Consumer Protection (E-Commerce) Rules, 2020, consumers enjoy unambiguous cancellation and return privileges:
            </p>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4 pt-2">
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200">
                <h3 className="font-bold text-neutral-900 text-xs mb-1">Pre-Dispatch Cancellation</h3>
                <p className="text-xs text-neutral-600">
                  You may cancel an order free of cancellation fees at any time while the order status is <em>Pending</em>, <em>Confirmed</em>, or <em>Processing</em> before physical shipment. Paid orders are automatically refunded to your original payment method.
                </p>
              </div>
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200">
                <h3 className="font-bold text-neutral-900 text-xs mb-1">{returnWindowDays !== null ? `${returnWindowDays}-Day Return Window` : 'No Returns'}</h3>
                <p className="text-xs text-neutral-600">
                  {returnWindowDays !== null ? (
                    <>For delivered items, customers may submit a return request within <strong>{returnWindowDays} calendar days</strong> from delivery. Upon approval and physical receipt of the returned item, a refund is credited within 5–7 business days.</>
                  ) : (
                    <>Delivered items can't be returned.</>
                  )}
                </p>
              </div>
            </div>
            <p className="text-xs text-neutral-500 pt-1">
              For full return conditions and procedures, refer to our dedicated <Link to={ROUTES.REFUND_POLICY} className="text-primary-600 underline font-medium">Return and Refund Policy</Link>.
            </p>
          </section>

          {/* Grievance Redressal Mechanism */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              6. Grievance Redressal Mechanism (Rule 4(4) Disclosure)
            </h2>
            <p>
              Under Rule 4(4) and Rule 4(5) of the Consumer Protection (E-Commerce) Rules, 2020, {storeName} maintains an active grievance redressal mechanism:
            </p>
            <div className="p-4 rounded-xl bg-amber-50/60 border border-amber-200 text-xs text-amber-950 space-y-1.5">
              <p><strong>Grievance Officer:</strong> {grievance.name || 'Consumer Grievance Redressal Officer'}</p>
              <p><strong>Designation:</strong> {grievance.designation || 'Consumer Grievance Redressal Officer'}</p>
              <p><strong>Grievance Contact Email:</strong> {grievance.email || supportEmail || '[Configured Support Email]'}</p>
              {grievance.phone && <p><strong>Telephone:</strong> {grievance.phone}</p>}
              <p><strong>Grievance Office Address:</strong> {grievance.address || registeredAddress || 'Registered Office Address'}</p>
              <p><strong>Acknowledgement SLA:</strong> Every consumer complaint is acknowledged with a unique ticket reference within <strong>48 hours</strong>.</p>
              <p><strong>Resolution SLA:</strong> Every verified consumer grievance is addressed and redressed within <strong>30 days (1 month)</strong> of receipt.</p>
            </div>
          </section>

          {/* Governing Law */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              7. Governing Law & Dispute Resolution
            </h2>
            <p className="text-xs text-neutral-600">
              These Terms and any non-contractual obligations arising out of or in connection with them shall be governed by and construed in accordance with the laws of India. Any dispute arising out of these Terms shall be subject to the exclusive jurisdiction of the competent courts in the jurisdiction where {storeName} operates.
            </p>
          </section>

          {/* Disclaimer Banner */}
          <div className="flex items-start gap-3 p-4 bg-neutral-100 rounded-2xl text-xs text-neutral-600">
            <AlertCircle className="w-5 h-5 text-neutral-500 shrink-0 mt-0.5" />
            <p>
              <strong>Compliance Notice:</strong> This document reflects the verified terms, order fulfillment cycles, and consumer protections active on the {storeName} platform. Platform administrators must ensure statutory corporate details (CIN and GSTIN) are configured prior to live commercial transactions.
            </p>
          </div>
        </div>
      </div>
    </div>
  );
}
