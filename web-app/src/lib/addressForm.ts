import type { AddressPayload } from '../services/addressService';
import { addressMetadataService, type CountryDetails } from '../services/addressMetadataService';

/** What the saved-address form holds while it is being filled in. */
export interface AddressFields {
  fullName: string;
  phone: string;
  address1: string;
  address2: string;
  city: string;
  state: string;
  postalCode: string;
  isDefault: boolean;
  addressType: 'shipping' | 'billing';
}

/** The form's errors by field (empty when it can be saved), by the rules of the chosen country. */
export function validateAddressForm(countryCode: string, fields: AddressFields, countryDetails: CountryDetails | null) {
  const { fullName, phone, address1, city, state, postalCode } = fields;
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

  return errs;
}

/** The address as the API takes it: trimmed, and without the parts the country doesn't use. */
export function addressPayload(countryCode: string, fields: AddressFields, countryDetails: CountryDetails | null): AddressPayload {
  const { fullName, phone, address1, address2, city, state, postalCode, isDefault, addressType } = fields;
  return {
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
}
