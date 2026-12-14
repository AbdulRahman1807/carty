// web-app/src/components/address/AddressFormModal.tsx
import React, { useState, useEffect, useRef, useId } from 'react';
import { X, Save, AlertCircle } from 'lucide-react';
import { Address, AddressPayload } from '../../services/addressService';
import { addressPayload, validateAddressForm, type AddressFields } from '../../lib/addressForm';
import {
  CountryDetails,
  addressMetadataService,
} from '../../services/addressMetadataService';
import CountrySelector from '../ui/CountrySelector';
import CityAutocomplete from '../ui/CityAutocomplete';
import { fillFromPin } from '../../lib/pinFill';
import { useModalDialog } from '../../hooks/useModalDialog';

interface AddressFormModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSave: (payload: AddressPayload) => Promise<boolean | void>;
  initialAddress?: Address | null;
  title?: string;
}

/** The state or region: a list when the country has one, otherwise typed. */
function StateField({ countryDetails, state, error, onChange, onPick }: {
  countryDetails: CountryDetails | null;
  state: string;
  error?: string;
  onChange: (state: string) => void;
  onPick: (state: string) => void;
}) {
  const id = useId();
  return (
    <div>
      <label htmlFor={id} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
        {countryDetails?.subdivision_label || 'State / Region'}{' '}
        {countryDetails?.subdivision_required && <span className="text-red-500">*</span>}
      </label>
      {countryDetails?.subdivisions && countryDetails.subdivisions.length > 0 ? (
        <select
          id={id}
          value={state}
          onChange={(e) => onPick(e.target.value)}
          className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
            error ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
          }`}
        >
          <option value="">Select {countryDetails.subdivision_label || 'state'}</option>
          {countryDetails.subdivisions.map((sub) => (
            <option key={sub.code} value={sub.name}>
              {sub.name}
            </option>
          ))}
        </select>
      ) : (
        <input
          id={id}
          type="text"
          value={state}
          onChange={(e) => onChange(e.target.value)}
          placeholder={`Enter ${countryDetails?.subdivision_label || 'region'}`}
          className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
            error ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
          }`}
        />
      )}
      {error && <p className="mt-1 text-xs text-red-500">{error}</p>}
    </div>
  );
}

/** The form starts from `initialAddress` (or empty) each time it opens: it mounts with the modal. */
export const AddressFormModal: React.FC<AddressFormModalProps> = (props) =>
  props.isOpen ? <AddressForm key={props.initialAddress?.id ?? 'new'} {...props} /> : null;

const AddressForm: React.FC<AddressFormModalProps> = ({
  onClose,
  onSave,
  initialAddress,
  title,
}) => {
  const [countryCode, setCountryCode] = useState(initialAddress?.country || 'IN');
  const [countryDetails, setCountryDetails] = useState<CountryDetails | null>(null);
  const [fullName, setFullName] = useState(initialAddress?.full_name || '');
  const [phone, setPhone] = useState(initialAddress?.phone_number || '');
  const [address1, setAddress1] = useState(initialAddress?.address_line_1 || '');
  const [address2, setAddress2] = useState(initialAddress?.address_line_2 || '');
  const [city, setCity] = useState(initialAddress?.city || '');
  const [state, setState] = useState(initialAddress?.state || '');
  const [postalCode, setPostalCode] = useState(initialAddress?.postal_code || '');
  const [isDefault, setIsDefault] = useState(initialAddress?.is_default || false);
  const [addressType] = useState<'shipping' | 'billing'>(initialAddress?.address_type || 'shipping');

  const [errors, setErrors] = useState<Record<string, string>>({});
  const [isSubmitting, setIsSubmitting] = useState(false);
  const titleId = useId();
  const fieldId = useId();
  // Not closed by Escape while saving: the answer is still to come.
  const dialogRef = useModalDialog<HTMLDivElement>(true, onClose, !isSubmitting);

  useEffect(() => {
    let mounted = true;
    addressMetadataService.getCountryDetails(countryCode).then(details => {
      if (mounted) {
        setCountryDetails(details);
      }
    });
    return () => {
      mounted = false;
    };
  }, [countryCode]);

  // Fills an empty state and city from the PIN (India Post's directory), as checkout does.
  const typed = useRef({ state, city });
  useEffect(() => {
    typed.current = { state, city };
  }, [state, city]);
  useEffect(() => {
    const pin = postalCode.replace(/\s+/g, '');
    if (countryCode.toUpperCase() !== 'IN' || !/^[1-9]\d{5}$/.test(pin)) return;

    let active = true;
    const timer = setTimeout(() => {
      addressMetadataService.lookupPin(countryCode, pin).then((place) => {
        if (!active || !place || place.status !== 'found') return;
        const filled = fillFromPin(typed.current, place);
        setState(filled.state);
        setCity(filled.city);
        setErrors((current) => ({ ...current, ...(filled.state ? { state: '' } : {}), ...(filled.city ? { city: '' } : {}) }));
      });
    }, 300);
    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [countryCode, postalCode]);

  const fields: AddressFields = { fullName, phone, address1, address2, city, state, postalCode, isDefault, addressType };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const errs = validateAddressForm(countryCode, fields, countryDetails);
    setErrors(errs);
    if (Object.keys(errs).length > 0) return;

    setIsSubmitting(true);
    try {
      const result = await onSave(addressPayload(countryCode, fields, countryDetails));
      if (result !== false) {
        onClose();
      }
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleCountryChange = (newCode: string) => {
    setCountryCode(newCode);
    setState(''); // Reset state when country changes
    setCity(''); // Reset city suggestions
    setErrors({});
  };

  return (
    <div data-modal-layer className="fixed inset-0 z-50 overflow-y-auto bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
      <div ref={dialogRef} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby={titleId} className="bg-white rounded-3xl max-w-lg w-full overflow-hidden shadow-2xl animate-in fade-in zoom-in-95">
        <div className="px-6 py-5 border-b border-gray-100 flex items-center justify-between bg-linear-to-r from-gray-50 to-white">
          <div>
            <h3 id={titleId} className="font-bold text-gray-900 text-lg">
              {title || (initialAddress ? 'Edit Address' : 'Add New Address')}
            </h3>
            <p className="text-xs text-gray-500 mt-0.5">
              Enter international or domestic delivery address details
            </p>
          </div>
          <button aria-label="Close"
            type="button"
            onClick={onClose}
            className="p-2 text-gray-400 hover:text-gray-600 rounded-full hover:bg-gray-100 transition-colors"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="p-6 space-y-4 max-h-[80vh] overflow-y-auto">
          {/* Country Selection */}
          <CountrySelector
            value={countryCode}
            onChange={handleCountryChange}
          />

          {!countryDetails?.delivery_supported && (
            <div className="p-3 bg-amber-50 border border-amber-200 rounded-xl flex items-start gap-2.5 text-xs text-amber-800">
              <AlertCircle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
              <span>
                <strong>Notice:</strong> Physical store shipping is currently only fulfilled within India. Addresses outside India can be saved to your address book for records.
              </span>
            </div>
          )}

          {/* Full Name */}
          <div>
            <label htmlFor={`${fieldId}-name`} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Full Name <span className="text-red-500">*</span>
            </label>
            <input
              id={`${fieldId}-name`}
              type="text"
              value={fullName}
              onChange={(e) => setFullName(e.target.value)}
              placeholder="e.g. John Doe / Priya Sharma"
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
                errors.fullName ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
            />
            {errors.fullName && <p className="mt-1 text-xs text-red-500">{errors.fullName}</p>}
          </div>

          {/* Phone Number with Country Dialing Code */}
          <div>
            <label htmlFor={`${fieldId}-phone`} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Phone Number <span className="text-red-500">*</span>
            </label>
            <div className="flex rounded-xl shadow-xs">
              <span className="inline-flex items-center px-3 rounded-l-xl border border-r-0 border-gray-300 bg-gray-50 text-gray-500 text-xs font-mono font-medium">
                {countryDetails?.phone_code || '+91'}
              </span>
              <input
                id={`${fieldId}-phone`}
                type="tel"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder={countryDetails?.phone_placeholder || '98765 43210'}
                className={`w-full px-3.5 py-2.5 bg-white border rounded-r-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
                  errors.phone ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
                }`}
              />
            </div>
            {errors.phone && <p className="mt-1 text-xs text-red-500">{errors.phone}</p>}
          </div>

          {/* Street Address */}
          <div>
            <label htmlFor={`${fieldId}-street`} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Street Address <span className="text-red-500">*</span>
            </label>
            <input
              id={`${fieldId}-street`}
              type="text"
              value={address1}
              onChange={(e) => setAddress1(e.target.value)}
              placeholder="House/flat no., building, street name"
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
                errors.address1 ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
            />
            {errors.address1 && <p className="mt-1 text-xs text-red-500">{errors.address1}</p>}
          </div>

          {/* Apartment / Suite / Landmark */}
          <div>
            <label htmlFor={`${fieldId}-street2`} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Apartment, Suite, Unit, Landmark <span className="text-gray-400 font-normal lowercase">(optional)</span>
            </label>
            <input
              id={`${fieldId}-street2`}
              type="text"
              value={address2}
              onChange={(e) => setAddress2(e.target.value)}
              placeholder="Apartment, suite, unit, floor, landmark"
              className="w-full px-3.5 py-2.5 bg-white border border-gray-300 rounded-xl text-sm focus:outline-hidden focus:border-indigo-500 focus:ring-2 focus:ring-indigo-100"
            />
          </div>

          {/* State / Province & City */}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            {countryDetails?.subdivision_type !== 'none' && (
              <StateField
                countryDetails={countryDetails}
                state={state}
                error={errors.state}
                onChange={setState}
                onPick={(picked) => {
                  setState(picked);
                  setCity(''); // Clear city when state changes
                }}
              />
            )}

            {/* City with Autocomplete + Unrestricted Manual Entry */}
            <CityAutocomplete
              countryCode={countryCode}
              stateName={state}
              value={city}
              onChange={setCity}
              onSelectSuggestion={(sug) => {
                setCity(sug.city);
                if (!postalCode && sug.postalCode) {
                  setPostalCode(sug.postalCode);
                }
              }}
              error={errors.city}
            />
          </div>

          {/* Postal Code */}
          <div>
            <label htmlFor={`${fieldId}-postal`} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              {countryDetails?.postal_label || 'Postal Code'}{' '}
              {countryDetails?.postal_required ? (
                <span className="text-red-500">*</span>
              ) : (
                <span className="text-gray-400 font-normal lowercase">(optional)</span>
              )}
            </label>
            <input
              id={`${fieldId}-postal`}
              type="text"
              value={postalCode}
              onChange={(e) => setPostalCode(e.target.value)}
              placeholder={countryDetails?.postal_placeholder || 'Enter postal code'}
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-hidden focus:ring-2 ${
                errors.postalCode ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
            />
            {errors.postalCode && <p className="mt-1 text-xs text-red-500">{errors.postalCode}</p>}
          </div>

          {/* Default Address Checkbox */}
          <div className="pt-2">
            <label className="flex items-center gap-2.5 cursor-pointer">
              <input
                type="checkbox"
                checked={isDefault}
                onChange={(e) => setIsDefault(e.target.checked)}
                className="w-4 h-4 rounded text-indigo-600 focus:ring-indigo-500 border-gray-300"
              />
              <span className="text-xs font-medium text-gray-700">
                Set as my default {addressType} address
              </span>
            </label>
          </div>

          {/* Actions */}
          <div className="pt-4 border-t border-gray-100 flex items-center justify-end gap-3">
            <button
              type="button"
              onClick={onClose}
              disabled={isSubmitting}
              className="px-4 py-2.5 border border-gray-200 text-gray-700 hover:bg-gray-50 text-sm font-semibold rounded-xl transition-colors"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={isSubmitting}
              className="inline-flex items-center gap-2 px-6 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-xl transition-colors shadow-xs shadow-indigo-200 disabled:opacity-60"
            >
              {isSubmitting ? (
                <span>Saving...</span>
              ) : (
                <>
                  <Save className="w-4 h-4" /> Save Address
                </>
              )}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};

export default AddressFormModal;

