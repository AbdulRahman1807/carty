import { ShieldCheck, Building2, Copy } from 'lucide-react';
import Input from '../../ui/Input';
import GrievanceOfficerSection from './GrievanceOfficerSection';
import type { ContactForm } from '../../../lib/storeSettings';
import type { EntityStructure, StorefrontLegal } from '../../../types/storefront';

interface Props {
  legal: StorefrontLegal;
  setLegal: (legal: StorefrontLegal) => void;
  contact: ContactForm;
}

/** The statutory disclosures: the operating entity, GST registration, the registered office and the grievance officer. */
export default function LegalDisclosuresCard({ legal, setLegal, contact }: Props) {
  return (
    <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-8">
      <div className="border-b pb-4">
        <div className="flex items-center gap-2 text-primary-600 mb-1">
          <ShieldCheck className="w-5 h-5" />
          <span className="text-xs font-bold uppercase tracking-wider">Statutory Compliance (LEGAL-01)</span>
        </div>
        <h2 className="text-lg font-bold text-neutral-900">Merchant Legal Disclosures & Identity</h2>
        <p className="text-xs text-neutral-500 mt-1">
          Statutory disclosures required by the Consumer Protection (E-Commerce) Rules, 2020 and the Digital Personal Data Protection Act, 2023.
          These verified details are published on your Terms of Service and Privacy Policy pages.
        </p>
        <p className="text-xs text-neutral-500 mt-1">
          Fields marked * are needed before the store can be published. You can save without them and finish later.
        </p>
      </div>

      {/* Section 1: Operating Entity & Structure */}
      <div className="space-y-4">
        <h3 className="text-sm font-bold text-neutral-900 flex items-center gap-2">
          <Building2 className="w-4 h-4 text-primary-600" />
          1. Operating Entity & Commercial Registration
        </h3>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
          <div>
            <label htmlFor="entity-structure" className="block text-xs font-semibold text-neutral-700 mb-1.5">
              Legal Entity Structure <span className="text-red-500">*</span>
            </label>
            <select
              id="entity-structure"
              value={legal.entity_structure || 'sole_proprietorship'}
              onChange={(e) => setLegal({ ...legal, entity_structure: e.target.value as EntityStructure })}
              className="w-full px-3.5 py-2.5 text-sm rounded-xl border border-neutral-300 bg-white focus:outline-hidden focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
            >
              <option value="sole_proprietorship">Sole Proprietorship (Individual / Merchant Owned)</option>
              <option value="partnership">Partnership Firm (Indian Partnership Act, 1932)</option>
              <option value="limited_liability_partnership">Limited Liability Partnership (LLP)</option>
              <option value="private_limited_company">Private Limited Company (Companies Act, 2013)</option>
              <option value="public_limited_company">Public Limited Company (Companies Act, 2013)</option>
              <option value="other">Other Entity Structure</option>
            </select>
            <p className="text-xs text-neutral-400 mt-1">
              Determines statutory identification requirements and tax audit retention periods.
            </p>
          </div>

          <div>
            <Input
              label="Registered Legal Entity / Trade Name"
              required
              value={legal.legal_entity_name || ''}
              onChange={(e) => setLegal({ ...legal, legal_entity_name: e.target.value })}
              placeholder="e.g. Carty Retail Private Limited or Abdul Rahman Enterprises"
              helperText="Statutory business name registered with government authorities. If left empty, the store name is used."
            />
          </div>

          <div className="md:col-span-2">
            <Input
              label={
                ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                  ? 'Corporate Identification Number (CIN) *'
                  : legal.entity_structure === 'limited_liability_partnership'
                  ? 'LLP Identification Number (LLPIN) *'
                  : 'Commercial Registration Identifier (Udyam / MSME / Trade License / Optional)'
              }
              value={legal.registration_number || ''}
              onChange={(e) => setLegal({ ...legal, registration_number: e.target.value.toUpperCase() })}
              placeholder={
                ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                  ? 'e.g. U74999MH2023PTC123456'
                  : legal.entity_structure === 'limited_liability_partnership'
                  ? 'e.g. AAA-1234'
                  : 'e.g. UDYAM-MH-01-0000000 or Registration Number'
              }
              helperText={
                ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                  ? 'Mandatory for incorporated companies under Section 128 of the Companies Act, 2013.'
                  : legal.entity_structure === 'limited_liability_partnership'
                  ? 'Mandatory for LLPs under Section 34 of the Limited Liability Partnership Act, 2008.'
                  : 'Optional for unregistered sole proprietorships; specify if registered under MSME or local authorities.'
              }
            />
          </div>
        </div>
      </div>

      {/* Section 2: Taxation & GST */}
      <div className="space-y-4 pt-4 border-t">
        <h3 className="text-sm font-bold text-neutral-900">2. Indirect Taxation & GST Identification</h3>

        <div className="space-y-4">
          <label className="flex items-start gap-3 p-3.5 rounded-xl border border-neutral-200 bg-neutral-50/60 cursor-pointer hover:bg-neutral-50 transition-colors">
            <input
              type="checkbox"
              checked={Boolean(legal.gst_exempt)}
              onChange={(e) => setLegal({ ...legal, gst_exempt: e.target.checked })}
              className="mt-0.5 rounded border-neutral-300 text-primary-600 focus:ring-primary-500 w-4 h-4"
            />
            <div className="text-xs space-y-0.5">
              <span className="font-semibold text-neutral-900">
                Business is exempt from GST registration
              </span>
              <p className="text-neutral-500">
                Check if annual turnover is below mandatory statutory thresholds (₹40 Lakhs for goods / ₹20 Lakhs for services in India) or exempt under Sections 23/24 of CGST Act.
              </p>
            </div>
          </label>

          {!legal.gst_exempt && (
            <div>
              <Input
                label="Goods and Services Tax Identification Number (GSTIN)"
                value={legal.gstin || ''}
                onChange={(e) => setLegal({ ...legal, gstin: e.target.value.toUpperCase() })}
                placeholder="15-character GSTIN, e.g. 29ABCDE1234F1Z5"
                helperText="15-character alphanumeric GSTIN used for tax invoice compliance and audit defense."
              />
            </div>
          )}
        </div>
      </div>

      {/* Section 3: Registered Office Address */}
      <div className="space-y-4 pt-4 border-t">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold text-neutral-900">3. Registered Office Physical Address</h3>
          {contact.address && (
            <button
              type="button"
              onClick={() => setLegal({ ...legal, registered_address: contact.address })}
              className="text-xs text-primary-600 hover:text-primary-700 font-semibold inline-flex items-center gap-1"
            >
              <Copy className="w-3.5 h-3.5" />
              <span>Copy from Contact Address</span>
            </button>
          )}
        </div>

        <div>
          <Input
            label="Registered Office Address"
            value={legal.registered_address || ''}
            onChange={(e) => setLegal({ ...legal, registered_address: e.target.value })}
            placeholder="Complete physical address (Street, Building/Suite, City, State, PIN Code, Country)"
            helperText="Physical address for statutory correspondence and legal jurisdiction. Do not use P.O. Box. If left empty, the address under Store details is used."
            required
          />
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-6 pt-2">
          <div>
            <Input
              label="Legal Contact / Customer Care Email"
              type="email"
              value={legal.customer_support_email || ''}
              onChange={(e) => setLegal({ ...legal, customer_support_email: e.target.value })}
              placeholder="legal@yourdomain.com or support@yourdomain.com"
              helperText="Published on your legal pages. If left empty, the Customer Support Email under Store details is used."
            />
          </div>
          <div>
            <Input
              label="Customer Care Telephone"
              type="tel"
              value={legal.customer_support_phone || ''}
              onChange={(e) => setLegal({ ...legal, customer_support_phone: e.target.value })}
              placeholder="+91 98765 43210"
              helperText="Customer care telephone line published on legal disclosures."
            />
          </div>
        </div>
      </div>

      {/* Section 4: Grievance Redressal Officer */}
      <GrievanceOfficerSection legal={legal} setLegal={setLegal} />
    </div>
  );
}
