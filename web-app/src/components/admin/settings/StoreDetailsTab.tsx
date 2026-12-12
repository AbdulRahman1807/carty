import BrandingUploader from '../BrandingUploader';
import Input from '../../ui/Input';
import { WORDING_LIMITS } from '../../../contexts/storefrontDefaults';
import { MAX_NOTIFICATION_EMAILS, notificationEmailsError } from '../../../utils/emailList';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<
    StoreSettingsState,
    | 'storeName' | 'setStoreName' | 'tagline' | 'setTagline' | 'description' | 'setDescription'
    | 'branding' | 'changeBranding' | 'contact' | 'setContact'
    | 'notificationEmails' | 'setNotificationEmails' | 'businessSettings' | 'setBusinessSettings'
    | 'returnReasons' | 'setReturnReasons' | 'reviewPrompt' | 'setReviewPrompt' | 'chatPlaceholder' | 'setChatPlaceholder'
  >;
}

/** Store details: the brand, the public contact and who gets the staff emails. */
export default function StoreDetailsTab({ settings }: Props) {
  const {
    storeName, setStoreName, tagline, setTagline, description, setDescription, branding, changeBranding,
    contact, setContact, notificationEmails, setNotificationEmails, businessSettings, setBusinessSettings,
    returnReasons, setReturnReasons, reviewPrompt, setReviewPrompt, chatPlaceholder, setChatPlaceholder,
  } = settings;
  return (
    <>
      {/* ── Brand ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-6">
        <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Brand Identity</h2>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
          <div>
            <Input
              label="Store Name"
              value={storeName}
              onChange={(e) => setStoreName(e.target.value)}
              required
              placeholder="My Store Name"
            />
            <p className="text-xs text-neutral-400 mt-1">Displayed in the store header, SEO tags, and order receipts.</p>
          </div>

          <div className="md:col-span-2">
            <Input
              label="Tagline"
              value={tagline}
              onChange={(e) => setTagline(e.target.value)}
              placeholder="e.g. Everyday essentials, delivered"
            />
          </div>

          <div className="md:col-span-2 flex flex-col gap-1.5">
            <label htmlFor="store-description" className="text-xs sm:text-sm font-medium text-neutral-700">Store Description</label>
            <textarea
              id="store-description"
              value={description}
              onChange={(e) => setDescription(e.target.value)}
              rows={3}
              placeholder="Briefly describe your store for customers and search engines..."
              className="w-full px-4 py-2.5 text-sm rounded-xl border border-neutral-300 focus:outline-hidden focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
            />
          </div>

          {/* Uploaded on their own (not with Save changes), so they take effect immediately. */}
          <div className="md:col-span-2 space-y-4">
            <BrandingUploader asset="logo" branding={branding} onChange={changeBranding} />
            <BrandingUploader asset="favicon" branding={branding} onChange={changeBranding} />
          </div>
        </div>
      </div>

      {/* ── Wording ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-6">
        <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Shopper wording</h2>

        <div className="flex flex-col gap-1.5">
          <label htmlFor="return-reasons" className="text-xs sm:text-sm font-medium text-neutral-700">Return reasons</label>
          <textarea
            id="return-reasons"
            value={returnReasons}
            onChange={(e) => setReturnReasons(e.target.value)}
            rows={6}
            aria-describedby="return-reasons-help"
            className="w-full px-4 py-2.5 text-sm rounded-xl border border-neutral-300 focus:outline-hidden focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
          />
          <p id="return-reasons-help" className="text-xs text-neutral-500">
            What a customer chooses from when returning an order. One per line, up to {WORDING_LIMITS.returnReasons}.
          </p>
        </div>
        <Input
          label="Review question"
          value={reviewPrompt}
          onChange={(e) => setReviewPrompt(e.target.value)}
          maxLength={WORDING_LIMITS.reviewPrompt}
          helperText="Shown in the empty review box. Left empty, the standard question is used."
        />
        <Input
          label="Chat box hint"
          value={chatPlaceholder}
          onChange={(e) => setChatPlaceholder(e.target.value)}
          maxLength={WORDING_LIMITS.chatPlaceholder}
          helperText="Shown in the shopping assistant's empty message box. Left empty, the standard hint is used."
        />
      </div>

      {/* ── Contact ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-6">
        <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Public Storefront Contact</h2>
        <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
          <div>
            <Input
              label="Customer Support Email"
              type="email"
              value={contact.email}
              onChange={(e) => setContact({ ...contact, email: e.target.value })}
              placeholder="support@yourdomain.com"
              helperText="Shown in your store's footer and Contact page, and used for customer emails (replies come here). If left empty, the customer-care email under Legal & tax is used."
            />
          </div>
          <div>
            <Input
              label="Phone Number"
              type="tel"
              value={contact.phone}
              onChange={(e) => setContact({ ...contact, phone: e.target.value })}
              placeholder="+91 98765 43210"
            />
          </div>
          <div className="md:col-span-2">
            <Input
              label="Physical / Registered Address"
              value={contact.address}
              onChange={(e) => setContact({ ...contact, address: e.target.value })}
              placeholder="123 Commerce Park, Suite 400, Mumbai, India"
            />
          </div>
        </div>
      </div>

      {/* ── Order notifications (staff emails) ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-xs border border-neutral-200/80 space-y-4">
        <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Order notifications</h2>
        <Input
          label="Order notification emails"
          value={notificationEmails}
          onChange={(e) => setNotificationEmails(e.target.value)}
          placeholder="orders@yourdomain.com, owner@yourdomain.com"
          error={notificationEmailsError(notificationEmails) || undefined}
          helperText={`Who gets an email for every new order, payment that needs review, and return request. Up to ${MAX_NOTIFICATION_EMAILS} addresses, separated by commas. If left empty, they go to the Customer Support Email.`}
        />
        <label className="flex items-start gap-3 text-sm font-medium text-neutral-800">
          <input
            type="checkbox"
            checked={businessSettings.review_requests_enabled}
            onChange={(e) => setBusinessSettings({ ...businessSettings, review_requests_enabled: e.target.checked })}
            className="mt-0.5 h-4 w-4 rounded border-neutral-300"
          />
          <span>
            Ask customers to review their order
            <span className="block text-xs font-normal text-neutral-500 mt-0.5">
              One email a week after delivery, to every customer, with a link that needs no sign-in. Nothing is offered in return, and orders being returned are skipped.
            </span>
          </span>
        </label>
      </div>
    </>
  );
}
