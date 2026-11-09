import { useStorefront } from '../../contexts/StorefrontContext';
import { ShieldCheck, Lock, UserX, Database, ArrowLeft } from 'lucide-react';
import { Link } from 'react-router-dom';
import { ROUTES } from '../../config/routes.constants';

export default function PrivacyPolicy() {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || 'Carty';
  const contact = storefront?.contact || {};
  const legal = storefront?.legal || {};
  const grievance = legal.grievance_officer || {};
  const registeredAddress = legal.registered_address || contact.address;
  const supportEmail = legal.customer_support_email || contact.email;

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
              <ShieldCheck className="w-6 h-6 text-primary-600" />
            </div>
            <span className="text-xs font-bold uppercase tracking-wider text-primary-600">Privacy & Data Governance</span>
          </div>
          <h1 className="text-3xl sm:text-4xl font-extrabold text-neutral-900 tracking-tight">
            Privacy Policy
          </h1>
          <p className="mt-3 text-sm text-neutral-500">
            Last Updated: October 28, 2026 · Formulated in accordance with the Information Technology (SPDI) Rules, 2011 and the Digital Personal Data Protection Act, 2023 framework
          </p>
        </div>

        {/* Content Body */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-sm border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
          {/* Introduction */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              1. Overview & Commitment
            </h2>
            <p>
              {storeName} (&quot;we&quot;, &quot;our&quot;, or &quot;us&quot;) respects the privacy of our visitors and customers (&quot;you&quot; or &quot;Data Principal&quot;). This Privacy Policy explains what personal data we collect, why we collect it, how it is processed and protected, and the controls available to you under applicable data protection laws in India.
            </p>
          </section>

          {/* Categories of Personal Data Collected */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Database className="w-4 h-4 text-primary-600" />
              2. Categories of Personal Data Collected
            </h2>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-xs text-neutral-900">Account Identity Data</h3>
                <p className="text-xs text-neutral-600">
                  Full name, email address, telephone/mobile number, encrypted password hash (bcrypt), and account creation timestamps.
                </p>
              </div>
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-xs text-neutral-900">Delivery & Address Data</h3>
                <p className="text-xs text-neutral-600">
                  Physical shipping street address, postal PIN code, city, state, country, and recipient telephone for courier delivery.
                </p>
              </div>
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-xs text-neutral-900">Transactional & Payment Data</h3>
                <p className="text-xs text-neutral-600">
                  Order numbers, itemized purchase history, order totals, Razorpay payment reference IDs, payment status, and refund operation logs.
                </p>
              </div>
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-xs text-neutral-900">Technical & Session Telemetry</h3>
                <p className="text-xs text-neutral-600">
                  IP address, user-agent headers, and authentication tokens for session security and fraud defense.
                </p>
              </div>
            </div>
          </section>

          {/* Purpose of Processing */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              3. Purpose & Legal Basis of Processing
            </h2>
            <ul className="list-disc pl-5 space-y-1.5 text-xs text-neutral-600">
              <li><strong>Order Fulfillment & Delivery:</strong> Validating delivery addresses, dispatching products through courier logistics, and sending order confirmation updates.</li>
              <li><strong>Payment Processing & Reconciliation:</strong> Processing payments through our authorized payment aggregator (Razorpay) and handling refunds.</li>
              <li><strong>Legal & Statutory Compliance:</strong> Satisfying mandatory statutory tax obligations (GST invoice retention) and accounting audits.</li>
              <li><strong>Security & Abuse Prevention:</strong> Detecting fraudulent checkouts, preventing credential abuse, and verifying authentication signatures.</li>
            </ul>
          </section>

          {/* Account Deletion & PII Anonymization */}
          <section className="bg-primary-50/40 rounded-2xl p-6 border border-primary-100 space-y-3">
            <h2 className="text-base font-bold text-neutral-900 flex items-center gap-2">
              <UserX className="w-5 h-5 text-primary-600" />
              4. Data Subject Rights, Account Deletion & PII Anonymization
            </h2>
            <p className="text-xs text-neutral-700">
              In alignment with Indian privacy frameworks—including the Information Technology (Reasonable Security Practices and Procedures and Sensitive Personal Data or Information) Rules, 2011 and the Digital Personal Data Protection Act, 2023—you have the right to request erasure of your personal data. This right is expressly qualified by mandatory statutory retention obligations under applicable Indian tax, accounting, and anti-fraud regulations. We implement this through our verified, automated deletion workflow:
            </p>
            <div className="space-y-2 text-xs">
              <div className="bg-white p-3 rounded-xl border border-primary-200/60">
                <p className="font-semibold text-neutral-900">What is Immediately Destroyed or Purged:</p>
                <p className="text-neutral-600">
                  Your active shopping cart, saved address book entries, customer-authored product reviews, and active login sessions (including stored IP addresses and user agents) are permanently purged from active operational tables. Any customer return requests are sanitized to remove free-text customer notes.
                </p>
              </div>
              <div className="bg-white p-3 rounded-xl border border-primary-200/60">
                <p className="font-semibold text-neutral-900">What is Anonymized in Historical Snapshots:</p>
                <p className="text-neutral-600">
                  Historical order records retain no direct customer identifiers. Your full name, telephone number, personal street address lines, and email are completely redacted into <em>Deleted Customer</em> and <em>[REDACTED]</em>.
                </p>
              </div>
              <div className="bg-white p-3 rounded-xl border border-primary-200/60">
                <p className="font-semibold text-neutral-900">What is Statutorily Retained (and Why):</p>
                <p className="text-neutral-600">
                  Where the operating merchant is a registered taxable person under Goods and Services Tax, Section 36 of the Central Goods and Services Tax Act, 2017 (CGST Act) mandates the retention of accounts and transaction records for at least <strong>72 months from the annual return (GSTR-9) due date</strong> for the relevant financial year. Destination State, City, and PIN code are retained solely to establish and verify geographic Place of Supply (pursuant to Section 10 of the Integrated Goods and Services Tax Act, 2017) for tax audit defense without identifying you personally. In addition, financial and payment references are retained pursuant to the statutory accounting laws applicable to the merchant&apos;s business entity structure (such as Section 128 of the Companies Act, 2013 for incorporated companies, Section 34 of the Limited Liability Partnership Act, 2008 for LLPs, or Section 44AA of the Income-tax Act, 1961 for sole proprietorships and partnerships).
                </p>
              </div>
            </div>
            <p className="text-xs text-neutral-600 pt-1">
              To exercise your right to deletion, navigate to your <Link to={ROUTES.PROFILE} className="text-primary-600 underline font-medium">Account Settings</Link> and select &quot;Delete Account&quot; with password verification. Guest shoppers may submit an erasure request directly to the Grievance Officer.
            </p>
          </section>

          {/* Data Security */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Lock className="w-4 h-4 text-primary-600" />
              5. Data Security Standards
            </h2>
            <p className="text-xs text-neutral-600">
              We employ comprehensive technical, administrative, and physical safeguards:
            </p>
            <ul className="list-disc pl-5 space-y-1 text-xs text-neutral-600">
              <li>All web traffic is encrypted in transit using industry-standard Transport Layer Security (TLS 1.3 / HTTPS).</li>
              <li>Passwords are salted and cryptographically hashed with bcrypt before database storage.</li>
              <li>Database queries are parameterized to eliminate SQL injection vulnerabilities.</li>
              <li>Cardholder data is never received or stored on our servers; payments are processed directly by Razorpay under PCI-DSS Level 1 compliance.</li>
            </ul>
          </section>

          {/* Grievance Officer & Contact */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              6. Data Protection Officer & Grievance Contact
            </h2>
            <p className="text-xs text-neutral-600">
              If you have any questions about this Privacy Policy, wish to exercise your data rights, or lodge a data-processing complaint, contact our Grievance Officer:
            </p>
            <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 text-xs text-neutral-700 space-y-1">
              <p><strong>Designation:</strong> {grievance.designation || 'Data Protection & Privacy Grievance Officer'}</p>
              <p><strong>Name:</strong> {grievance.name || 'Privacy Grievance Officer'}</p>
              <p><strong>Email:</strong> {grievance.email || supportEmail || '[Configured Support Email]'}</p>
              {grievance.phone && <p><strong>Telephone:</strong> {grievance.phone}</p>}
              <p><strong>Address:</strong> {grievance.address || registeredAddress || 'Registered Office Address'}</p>
              <p><strong>Response Timeline:</strong> Acknowledgement within 48 hours; resolution within 30 days (pursuant to Digital Personal Data Protection Act, 2023 framework).</p>
            </div>
          </section>
        </div>
      </div>
    </div>
  );
}
