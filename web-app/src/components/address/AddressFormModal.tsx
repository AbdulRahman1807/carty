// web-app/src/components/address/AddressFormModal.tsx
import React, { useState, useEffect, useRef } from 'react';
import { X, Save, AlertCircle } from 'lucide-react';
import { Address, AddressPayload } from '../../services/addressService';
import {
  CountryDetails,
  addressMetadataService,
} from '../../services/addressMetadataService';
import CountrySelector from '../ui/CountrySelector';
import CityAutocomplete from '../ui/CityAutocomplete';
import { fillFromPin } from '../../lib/pinFill';

interface AddressFormModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSave: (payload: AddressPayload) => Promise<boolean | void>;
  initialAddress?: Address | null;
  title?: string;
}

export const AddressFormModal: React.FC<AddressFormModalProps> = ({
  isOpen,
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
  const [addressType, setAddressType] = useState<'shipping' | 'billing'>(initialAddress?.address_type || 'shipping');

  const [errors, setErrors] = useState<Record<string, string>>({});
  const [isSubmitting, setIsSubmitting] = useState(false);

  useEffect(() => {
    if (initialAddress) {
      setCountryCode(initialAddress.country || 'IN');
      setFullName(initialAddress.full_name || '');
      setPhone(initialAddress.phone_number || '');
      setAddress1(initialAddress.address_line_1 || '');
      setAddress2(initialAddress.address_line_2 || '');
      setCity(initialAddress.city || '');
      setState(initialAddress.state || '');
      setPostalCode(initialAddress.postal_code || '');
      setIsDefault(initialAddress.is_default || false);
      setAddressType(initialAddress.address_type || 'shipping');
    } else {
      setCountryCode('IN');
      setFullName('');
      setPhone('');
      setAddress1('');
      setAddress2('');
      setCity('');
      setState('');
      setPostalCode('');
      setIsDefault(false);
      setAddressType('shipping');
    }
    setErrors({});
  }, [initialAddress, isOpen]);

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
  typed.current = { state, city };
  useEffect(() => {
    const pin = postalCode.replace(/\s+/g, '');
    if (!isOpen || countryCode.toUpperCase() !== 'IN' || !/^[1-9]\d{5}$/.test(pin)) return;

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
  }, [isOpen, countryCode, postalCode]);

  if (!isOpen) return null;

  const validate = (): boolean => {
    const errs: Record<string, string> = {};

    if (!fullName.trim() || fullName.trim().length < 2) {
      errs.fullName = 'Full Name must be at least 2 characters.';
    }

    const phoneValidation = addressMetadataService.validatePhone(countryCode, phone);
    if (!phoneValidation.valid) {
      errs.phone = phoneValidation.error || 'Please enter a valid phone number.';
    }

    if (!address1.trim() || address1.trim().length < 3) {
      errs.address1 = 'Street address must be at least 3 characters.';
    }

    if (!city.trim() || city.trim().length < 2) {
      errs.city = 'City is required.';
    }

    if (countryDetails?.subdivision_required && !state.trim()) {
      errs.state = `Please select a ${countryDetails.subdivision_label || 'state'}.`;
    }

    const postalValidation = addressMetadataService.validatePostalCode(
      countryCode,
      postalCode,
      countryDetails?.postal_required ?? true
    );
    if (!postalValidation.valid) {
      errs.postalCode = postalValidation.error || 'Please enter a valid postal code.';
    }

    setErrors(errs);
    return Object.keys(errs).length === 0;
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!validate()) return;

    setIsSubmitting(true);
    try {
      const payload: AddressPayload = {
        full_name: fullName.trim(),
        phone_number: phone.trim(),
        country: countryCode.toUpperCase(),
        address_line_1: address1.trim(),
        address_line_2: address2.trim() || undefined,
        city: city.trim(),
        state: countryDetails?.subdivision_type === 'none' ? undefined : state.trim() || undefined,
        postal_code: countryDetails?.postal_required === false && !postalCode.trim() ? undefined : postalCode.trim(),
        is_default: isDefault,
        address_type: addressType,
      };

      const result = await onSave(payload);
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
    <div className="fixed inset-0 z-50 overflow-y-auto bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-white rounded-3xl max-w-lg w-full overflow-hidden shadow-2xl animate-in fade-in zoom-in-95">
        <div className="px-6 py-5 border-b border-gray-100 flex items-center justify-between bg-gradient-to-r from-gray-50 to-white">
          <div>
            <h3 className="font-bold text-gray-900 text-lg">
              {title || (initialAddress ? 'Edit Address' : 'Add New Address')}
            </h3>
            <p className="text-xs text-gray-500 mt-0.5">
              Enter international or domestic delivery address details
            </p>
          </div>
          <button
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
            <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Full Name <span className="text-red-500">*</span>
            </label>
            <input
              type="text"
              value={fullName}
              onChange={(e) => setFullName(e.target.value)}
              placeholder="e.g. John Doe / Priya Sharma"
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-none focus:ring-2 ${
                errors.fullName ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
            />
            {errors.fullName && <p className="mt-1 text-xs text-red-500">{errors.fullName}</p>}
          </div>

          {/* Phone Number with Country Dialing Code */}
          <div>
            <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Phone Number <span className="text-red-500">*</span>
            </label>
            <div className="flex rounded-xl shadow-sm">
              <span className="inline-flex items-center px-3 rounded-l-xl border border-r-0 border-gray-300 bg-gray-50 text-gray-500 text-xs font-mono font-medium">
                {countryDetails?.phone_code || '+91'}
              </span>
              <input
                type="tel"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder={countryDetails?.phone_placeholder || '98765 43210'}
                className={`w-full px-3.5 py-2.5 bg-white border rounded-r-xl text-sm transition-all focus:outline-none focus:ring-2 ${
                  errors.phone ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
                }`}
              />
            </div>
            {errors.phone && <p className="mt-1 text-xs text-red-500">{errors.phone}</p>}
          </div>

          {/* Street Address */}
          <div>
            <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Street Address <span className="text-red-500">*</span>
            </label>
            <input
              type="text"
              value={address1}
              onChange={(e) => setAddress1(e.target.value)}
              placeholder="House/flat no., building, street name"
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-none focus:ring-2 ${
                errors.address1 ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
              }`}
            />
            {errors.address1 && <p className="mt-1 text-xs text-red-500">{errors.address1}</p>}
          </div>

          {/* Apartment / Suite / Landmark */}
          <div>
            <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              Apartment, Suite, Unit, Landmark <span className="text-gray-400 font-normal lowercase">(optional)</span>
            </label>
            <input
              type="text"
              value={address2}
              onChange={(e) => setAddress2(e.target.value)}
              placeholder="Apartment, suite, unit, floor, landmark"
              className="w-full px-3.5 py-2.5 bg-white border border-gray-300 rounded-xl text-sm focus:outline-none focus:border-indigo-500 focus:ring-2 focus:ring-indigo-100"
            />
          </div>

          {/* State / Province & City */}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            {countryDetails?.subdivision_type !== 'none' && (
              <div>
                <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
                  {countryDetails?.subdivision_label || 'State / Region'}{' '}
                  {countryDetails?.subdivision_required && <span className="text-red-500">*</span>}
                </label>
                {countryDetails?.subdivisions && countryDetails.subdivisions.length > 0 ? (
                  <select
                    value={state}
                    onChange={(e) => {
                      setState(e.target.value);
                      setCity(''); // Clear city when state changes
                    }}
                    className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-none focus:ring-2 ${
                      errors.state ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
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
                    type="text"
                    value={state}
                    onChange={(e) => setState(e.target.value)}
                    placeholder={`Enter ${countryDetails?.subdivision_label || 'region'}`}
                    className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-none focus:ring-2 ${
                      errors.state ? 'border-red-300 focus:ring-red-100' : 'border-gray-300 focus:border-indigo-500 focus:ring-indigo-100'
                    }`}
                  />
                )}
                {errors.state && <p className="mt-1 text-xs text-red-500">{errors.state}</p>}
              </div>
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
            <label className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
              {countryDetails?.postal_label || 'Postal Code'}{' '}
              {countryDetails?.postal_required ? (
                <span className="text-red-500">*</span>
              ) : (
                <span className="text-gray-400 font-normal lowercase">(optional)</span>
              )}
            </label>
            <input
              type="text"
              value={postalCode}
              onChange={(e) => setPostalCode(e.target.value)}
              placeholder={countryDetails?.postal_placeholder || 'Enter postal code'}
              className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all focus:outline-none focus:ring-2 ${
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
              className="inline-flex items-center gap-2 px-6 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-xl transition-colors shadow-sm shadow-indigo-200 disabled:opacity-60"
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

