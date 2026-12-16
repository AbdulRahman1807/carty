import { useStorefront } from '../../contexts/useStorefront';
import { Mail, Phone, MapPin, Clock, Shield, ArrowLeft, MessageSquare, AlertCircle } from 'lucide-react';
import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';

export default function ContactUs() {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || 'Carty';
  const contact = storefront?.contact || {};
  const grievance = storefront?.legal?.grievance_officer || {};
  const legal = storefront?.legal || {};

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
              <MessageSquare className="w-6 h-6 text-primary-600" />
            </div>
            <span className="text-xs font-bold uppercase tracking-wider text-primary-600">Help & Consumer Support</span>
          </div>
          <h1 className="text-3xl sm:text-4xl font-extrabold text-neutral-900 tracking-tight">
            Contact Us & Grievance Redressal
          </h1>
          <p className="mt-3 text-sm text-neutral-500">
            Reach customer assistance or submit formal grievances under the Consumer Protection (E-Commerce) Rules, 2020
          </p>
        </div>

        {/* Channels Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-5 mb-8">
          <div className="bg-white rounded-2xl p-6 shadow-xs border border-neutral-200/80 flex flex-col items-center text-center">
            <div className="w-12 h-12 rounded-2xl bg-primary-50 text-primary-600 flex items-center justify-center mb-4">
              <Mail className="w-6 h-6" />
            </div>
            <h2 className="text-sm font-bold text-neutral-900">Email Support</h2>
            <p className="text-xs text-neutral-500 mt-1 mb-3">Responses within 24 business hours</p>
            {contact.email ? (
              <a
                href={`mailto:${contact.email}`}
                className="text-xs font-semibold text-primary-600 hover:text-primary-700 break-all"
              >
                {contact.email}
              </a>
            ) : (
              <span className="text-xs text-neutral-400 font-medium">[Configured Support Email]</span>
            )}
          </div>

          <div className="bg-white rounded-2xl p-6 shadow-xs border border-neutral-200/80 flex flex-col items-center text-center">
            <div className="w-12 h-12 rounded-2xl bg-emerald-50 text-emerald-600 flex items-center justify-center mb-4">
              <Phone className="w-6 h-6" />
            </div>
            <h2 className="text-sm font-bold text-neutral-900">Phone Care</h2>
            <p className="text-xs text-neutral-500 mt-1 mb-3">Mon–Sat, 10:00 AM – 6:00 PM IST</p>
            {contact.phone ? (
              <a
                href={`tel:${contact.phone}`}
                className="text-xs font-semibold text-emerald-600 hover:text-emerald-700"
              >
                {contact.phone}
              </a>
            ) : (
              <span className="text-xs text-neutral-400 font-medium">[Configured Helpline Number]</span>
            )}
          </div>

          <div className="bg-white rounded-2xl p-6 shadow-xs border border-neutral-200/80 flex flex-col items-center text-center">
            <div className="w-12 h-12 rounded-2xl bg-indigo-50 text-indigo-600 flex items-center justify-center mb-4">
              <MapPin className="w-6 h-6" />
            </div>
            <h2 className="text-sm font-bold text-neutral-900">Registered Office</h2>
            <p className="text-xs text-neutral-500 mt-1 mb-3">Physical Mail & Returns</p>
            <p className="text-xs text-neutral-700 font-medium">
              {contact.address || '[Storefront Configuration Required: Specify Registered Office Address in Admin Settings]'}
            </p>
          </div>
        </div>

        {/* Detailed Information */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-xs border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
          {/* Section 1: Customer Care Operating Hours */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Clock className="w-4 h-4 text-primary-600" />
              1. Customer Care Timelines & Standards
            </h2>
            <p className="text-xs text-neutral-600">
              Our dedicated support team is available Monday through Saturday between 10:00 AM and 6:00 PM Indian Standard Time (IST), excluding recognized national public holidays. For all inquiries regarding order status, shipment tracking, cancellation, and returns, we recommend quoting your 16-character alphanumeric Order Number (e.g. <code>ORD-...</code>) for expedited assistance.
            </p>
          </section>

          {/* Section 2: Statutory Grievance Redressal Mechanism */}
          <section className="bg-amber-50/60 rounded-2xl p-6 border border-amber-200 space-y-3">
            <h2 className="text-base font-bold text-amber-950 flex items-center gap-2">
              <Shield className="w-5 h-5 text-amber-600" />
              2. Statutory Grievance Redressal Officer (Rule 4(4) Disclosure)
            </h2>
            <p className="text-xs text-amber-900 leading-relaxed">
              In accordance with Rule 4(4) and Rule 4(5) of the Consumer Protection (E-Commerce) Rules, 2020 notified under the Consumer Protection Act, 2019, any consumer complaint or grievance regarding platform services, defective products, or data privacy may be formally escalated to our designated Grievance Officer:
            </p>
            <div className="bg-white p-4 rounded-xl border border-amber-200 text-xs text-neutral-800 space-y-2">
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                <div>
                  <span className="text-neutral-500 block">Grievance Officer:</span>
                  <span className="font-bold text-neutral-900">{grievance.name || '[Configured Grievance Officer Name]'}</span>
                </div>
                <div>
                  <span className="text-neutral-500 block">Designation:</span>
                  <span className="font-bold text-neutral-900">{grievance.designation || 'Consumer Grievance & Compliance Officer'}</span>
                </div>
                <div>
                  <span className="text-neutral-500 block">Platform Brand:</span>
                  <span className="font-bold text-neutral-900">{storeName}</span>
                </div>
                <div>
                  <span className="text-neutral-500 block">Grievance Email:</span>
                  <span className="font-bold text-neutral-900">{grievance.email || legal.customer_support_email || contact.email || '[Configured Grievance Email]'}</span>
                </div>
                <div>
                  <span className="text-neutral-500 block">Grievance Telephone:</span>
                  <span className="font-bold text-neutral-900">{grievance.phone || legal.customer_support_phone || contact.phone || '[Configured Grievance Phone]'}</span>
                </div>
              </div>
              <div className="pt-2 border-t border-neutral-100">
                <span className="text-neutral-500 block">Postal Address:</span>
                <span className="font-medium text-neutral-800">
                  {grievance.address || legal.registered_address || contact.address || '[Storefront Configuration Required: Specify Registered Grievance Office Address in Admin Settings]'}
                </span>
              </div>
            </div>
            <div className="space-y-1 text-xs text-amber-900 pt-1">
              <p>
                <strong>Complaint Acknowledgement SLA:</strong> The Grievance Officer shall acknowledge receipt of any consumer complaint within <strong>48 hours</strong> and issue a unique ticket reference number.
              </p>
              <p>
                <strong>Complaint Resolution SLA:</strong> The complaint shall be redressed and disposed of within <strong>30 days (1 month)</strong> from the date of its receipt.
              </p>
            </div>
          </section>

          {/* Statutory Registration Requirement Banner */}
          <div className="flex items-start gap-3 p-4 bg-neutral-100 rounded-2xl text-xs text-neutral-600">
            <AlertCircle className="w-5 h-5 text-neutral-500 shrink-0 mt-0.5" />
            <p>
              <strong>Corporate Entity Notice:</strong> Platform merchants must ensure their legal entity name, applicable commercial registration identifier (CIN, LLPIN, or business registration), registered office address, GSTIN, and appointed Grievance Officer details are configured in Storefront Settings to complete commercial disclosures.
            </p>
          </div>
        </div>
      </div>
    </div>
  );
}
