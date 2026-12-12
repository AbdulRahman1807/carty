import type { FormEvent, ReactNode } from 'react';
import { AlertTriangle, Home, Mail, User } from 'lucide-react';
import Input from '../ui/Input';
import CountrySelector from '../ui/CountrySelector';
import CityAutocomplete from '../ui/CityAutocomplete';
import type { ShippingFormState } from '../../hooks/useShippingForm';
import PinStateNotice from './PinStateNotice';

/** The form for an address typed by hand. `actions` are the buttons shown below it on small screens. */
export default function ShippingForm({ shipping, signedIn, onSubmit, actions }: {
  shipping: ShippingFormState;
  signedIn: boolean;
  onSubmit: (e: FormEvent) => void;
  actions: ReactNode;
}) {
  const {
    shippingInfo, setShippingInfo, fieldErrors, setFieldErrors, countryDetails, pinStateCheck, saveAddress, setSaveAddress,
    checkField, handleCountryChange, handleStateChange,
  } = shipping;

  return (
    <form id="checkout-shipping-form" onSubmit={onSubmit} className="space-y-5">
      {/* Country Selector */}
      <CountrySelector
        value={shippingInfo.country}
        onChange={handleCountryChange}
      />

      {countryDetails && !countryDetails.delivery_supported && (
        <div className="p-3.5 bg-amber-50 border border-amber-200 rounded-xl text-amber-800 text-xs flex items-start gap-2.5">
          <AlertTriangle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
          <div>
            <strong>Delivery Unavailable:</strong> Shipping is currently only fulfilled within India. Delivery to {countryDetails.name} is not available. Please choose or enter an Indian address to complete checkout.
          </div>
        </div>
      )}

      <Input
        label="Full Name"
        placeholder="Full Name"
        value={shippingInfo.fullName}
        onBlur={() => checkField('fullName')}
        onChange={(e) => {
          setShippingInfo({ ...shippingInfo, fullName: e.target.value });
          if (fieldErrors.fullName) setFieldErrors(prev => ({ ...prev, fullName: '' }));
        }}
        leftIcon={<User className="w-4 h-4" />}
        error={fieldErrors.fullName}
        required
      />

      <div className="grid sm:grid-cols-2 gap-5">
        <Input
          type="email"
          label="Email"
          placeholder="Email Address"
          value={shippingInfo.email}
          onBlur={() => checkField('email')}
          onChange={(e) => {
            setShippingInfo({ ...shippingInfo, email: e.target.value });
            if (fieldErrors.email) setFieldErrors(prev => ({ ...prev, email: '' }));
          }}
          leftIcon={<Mail className="w-4 h-4" />}
          error={fieldErrors.email}
          required
        />

        <div>
          <label htmlFor="shipping-phone" className="block text-sm font-medium text-neutral-700 mb-1.5">
            Phone Number <span className="text-red-500">*</span>
          </label>
          <div className="flex rounded-xl shadow-xs">
            <span className="inline-flex items-center px-3 rounded-l-xl border border-r-0 border-gray-300 bg-gray-50 text-gray-500 text-xs font-mono font-medium">
              {countryDetails?.phone_code || '+91'}
            </span>
            <input
              id="shipping-phone"
              type="tel"
              value={shippingInfo.phone}
              placeholder={countryDetails?.phone_placeholder || '98765 43210'}
              onBlur={() => checkField('phone')}
              onChange={(e) => {
                setShippingInfo({ ...shippingInfo, phone: e.target.value });
                if (fieldErrors.phone) setFieldErrors(prev => ({ ...prev, phone: '' }));
              }}
              className={`w-full rounded-r-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-hidden focus:ring-2 ${
                fieldErrors.phone
                  ? 'border-red-500 border-2 focus:ring-red-100'
                  : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
              required
            />
          </div>
          {fieldErrors.phone && (
            <p role="alert" className="text-xs text-red-600 mt-1">
              {fieldErrors.phone}
            </p>
          )}
        </div>
      </div>

      <Input
        label="Address"
        placeholder="Street address, house/flat, landmark"
        value={shippingInfo.address}
        onBlur={() => checkField('address')}
        onChange={(e) => {
          setShippingInfo({ ...shippingInfo, address: e.target.value });
          if (fieldErrors.address) setFieldErrors(prev => ({ ...prev, address: '' }));
        }}
        leftIcon={<Home className="w-4 h-4" />}
        error={fieldErrors.address}
        required
      />

      <div className="grid sm:grid-cols-3 gap-5">
        <div className="w-full">
          <label htmlFor="shipping-postal" className="block text-sm font-medium text-neutral-700 mb-1.5">
            {countryDetails?.postal_label || 'ZIP Code'}{' '}
            {countryDetails?.postal_required ? (
              <span className="text-red-500">*</span>
            ) : (
              <span className="text-gray-400 font-normal lowercase">(optional)</span>
            )}
          </label>
          <input
            id="shipping-postal"
            type="text"
            value={shippingInfo.zipCode}
            placeholder={countryDetails?.postal_placeholder || 'Postal code'}
            onBlur={() => checkField('zipCode')}
            onChange={(e) => {
              setShippingInfo({
                ...shippingInfo,
                zipCode: e.target.value,
              });
              if (fieldErrors.zipCode) setFieldErrors(prev => ({ ...prev, zipCode: '' }));
            }}
            className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-hidden focus:ring-2 ${
              fieldErrors.zipCode ? 'border-red-500 border-2' : 'border-neutral-300'
            }`}
            required={countryDetails?.postal_required ?? true}
          />
          {fieldErrors.zipCode && (
            <p role="alert" className="text-xs text-red-600 mt-1.5">
              {fieldErrors.zipCode}
            </p>
          )}
        </div>

        {countryDetails?.subdivision_type !== 'none' && (
          <div className="w-full">
            <label className="block text-sm font-medium text-neutral-700 mb-1.5" htmlFor="shipping-state">
              {countryDetails?.subdivision_label || 'State / Region'}{' '}
              {countryDetails?.subdivision_required && <span className="text-red-500">*</span>}
            </label>
            {countryDetails?.subdivisions && countryDetails.subdivisions.length > 0 ? (
              <select
                id="shipping-state"
                value={shippingInfo.state}
                onBlur={() => checkField('state')}
                onChange={(e) => {
                  handleStateChange(e.target.value);
                  if (fieldErrors.state) setFieldErrors(prev => ({ ...prev, state: '' }));
                }}
                required={countryDetails?.subdivision_required}
                className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-hidden focus:ring-2 focus:ring-primary-500 ${
                  fieldErrors.state ? 'border-red-500 border-2' : 'border-neutral-300'
                }`}
              >
                <option value="">Select {countryDetails.subdivision_label || 'State'}</option>
                {countryDetails.subdivisions.map((sub) => (
                  <option key={sub.code} value={sub.name}>
                    {sub.name}
                  </option>
                ))}
              </select>
            ) : (
              <input
                id="shipping-state"
                type="text"
                value={shippingInfo.state}
                onBlur={() => checkField('state')}
                onChange={(e) => {
                  handleStateChange(e.target.value);
                  if (fieldErrors.state) setFieldErrors(prev => ({ ...prev, state: '' }));
                }}
                placeholder={`Enter ${countryDetails?.subdivision_label || 'State'}`}
                className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-hidden focus:ring-2 focus:ring-primary-500 ${
                  fieldErrors.state ? 'border-red-500 border-2' : 'border-neutral-300'
                }`}
              />
            )}
            {fieldErrors.state && (
              <p role="alert" className="text-xs text-red-600 mt-1.5">
                {fieldErrors.state}
              </p>
            )}
          </div>
        )}

        <div className="w-full">
          <CityAutocomplete
            countryCode={shippingInfo.country}
            stateName={shippingInfo.state}
            value={shippingInfo.city}
            onChange={(city) => {
              setShippingInfo({ ...shippingInfo, city });
              if (fieldErrors.city) setFieldErrors(prev => ({ ...prev, city: '' }));
            }}
            onSelectSuggestion={(sug) => {
              setShippingInfo(prev => ({
                ...prev,
                city: sug.city,
                zipCode: (!prev.zipCode && sug.postalCode) ? sug.postalCode : prev.zipCode,
              }));
              if (fieldErrors.city) setFieldErrors(prev => ({ ...prev, city: '' }));
            }}
            error={fieldErrors.city}
          />
        </div>

      </div>
      <PinStateNotice check={pinStateCheck} selectedState={shippingInfo.state} />

      {signedIn && (
        <label className="flex items-center gap-2 text-sm text-neutral-700 cursor-pointer">
          <input
            type="checkbox"
            checked={saveAddress}
            onChange={(e) => setSaveAddress(e.target.checked)}
            className="w-4 h-4 rounded border-gray-300 text-primary-600 focus:ring-primary-500"
          />
          Save this address to my account
        </label>
      )}

      <div className="lg:hidden">
        {actions}
      </div>
    </form>
  );
}
