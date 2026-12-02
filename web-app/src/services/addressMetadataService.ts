// web-app/src/services/addressMetadataService.ts
import { apiClient } from '../api/apiService';

export interface CountrySubdivision {
  code: string;
  name: string;
}

export interface CountrySummary {
  code: string;
  name: string;
  phone_code: string;
  postal_label: string;
  postal_required: boolean;
  subdivision_type: string;
  subdivision_label: string | null;
  subdivision_required: boolean;
  delivery_supported: boolean;
}

export interface CountryDetails extends CountrySummary {
  phone_placeholder?: string;
  postal_placeholder?: string;
  subdivisions: CountrySubdivision[];
}

export interface AutocompleteSuggestion {
  place_id: string;
  description: string;
  main_text: string;
  secondary_text: string;
  postal_code?: string;
  provider: string;
}

export interface AddressValidationResult {
  valid: boolean;
  verdict: 'confirmed' | 'plausible' | 'unconfirmed' | 'unserviceable' | 'error';
  standardized_address: {
    address_line_1?: string;
    address_line_2?: string;
    landmark?: string;
    city?: string;
    state?: string;
    postal_code?: string;
    country?: string;
  };
  original_address: Record<string, unknown>;
  differences: Record<string, { original: string; standardized: string }>;
  geocode?: {
    latitude: number;
    longitude: number;
    accuracy: string;
    region?: string;
  } | null;
  provider: string;
  metadata?: Record<string, unknown>;
  messages?: string[];
}

export interface PinStateCheck {
  status: 'match' | 'mismatch' | 'unknown';
  pin: string;
  selected_state: string | null;
  expected_states: string[];
}

/** Where India Post delivers a PIN: state and city are null unless the directory is unambiguous. */
export interface PinPlace {
  status: 'found' | 'unknown';
  pin: string;
  state: string | null;
  city: string | null;
  states: string[];
}

/** Whether the store delivers to a PIN and how long it takes, for the product page. */
export interface DeliveryEstimate {
  pin: string;
  serviceable: boolean;
  message: string | null;
  delivery_days: string | null;
  delivery_label: string | null;
  state: string | null;
  city: string | null;
}

// Built-in offline fallback data conforming to Google libaddressinput / ISO 3166
const DEFAULT_COUNTRIES: CountrySummary[] = [
  {
    code: 'IN',
    name: 'India',
    phone_code: '+91',
    postal_label: 'PIN Code',
    postal_required: true,
    subdivision_type: 'state',
    subdivision_label: 'State / Union Territory',
    subdivision_required: true,
    delivery_supported: true,
  },
  {
    code: 'US',
    name: 'United States',
    phone_code: '+1',
    postal_label: 'ZIP Code',
    postal_required: true,
    subdivision_type: 'state',
    subdivision_label: 'State',
    subdivision_required: true,
    delivery_supported: false,
  },
  {
    code: 'GB',
    name: 'United Kingdom',
    phone_code: '+44',
    postal_label: 'Postcode',
    postal_required: true,
    subdivision_type: 'county',
    subdivision_label: 'County / Region',
    subdivision_required: false,
    delivery_supported: false,
  },
  {
    code: 'CA',
    name: 'Canada',
    phone_code: '+1',
    postal_label: 'Postal Code',
    postal_required: true,
    subdivision_type: 'province',
    subdivision_label: 'Province / Territory',
    subdivision_required: true,
    delivery_supported: false,
  },
  {
    code: 'AU',
    name: 'Australia',
    phone_code: '+61',
    postal_label: 'Postal Code',
    postal_required: true,
    subdivision_type: 'state',
    subdivision_label: 'State / Territory',
    subdivision_required: true,
    delivery_supported: false,
  },
  {
    code: 'AE',
    name: 'United Arab Emirates',
    phone_code: '+971',
    postal_label: 'Postal Code',
    postal_required: false,
    subdivision_type: 'emirate',
    subdivision_label: 'Emirate',
    subdivision_required: true,
    delivery_supported: false,
  },
  {
    code: 'DE',
    name: 'Germany',
    phone_code: '+49',
    postal_label: 'Postal Code',
    postal_required: true,
    subdivision_type: 'state',
    subdivision_label: 'State (Bundesland)',
    subdivision_required: false,
    delivery_supported: false,
  },
  {
    code: 'FR',
    name: 'France',
    phone_code: '+33',
    postal_label: 'Postal Code',
    postal_required: true,
    subdivision_type: 'region',
    subdivision_label: 'Region',
    subdivision_required: false,
    delivery_supported: false,
  },
  {
    code: 'SG',
    name: 'Singapore',
    phone_code: '+65',
    postal_label: 'Postal Code',
    postal_required: true,
    subdivision_type: 'none',
    subdivision_label: null,
    subdivision_required: false,
    delivery_supported: false,
  },
];

const INDIA_SUBDIVISIONS: CountrySubdivision[] = [
  { code: 'AN', name: 'Andaman and Nicobar Islands' },
  { code: 'AP', name: 'Andhra Pradesh' },
  { code: 'AR', name: 'Arunachal Pradesh' },
  { code: 'AS', name: 'Assam' },
  { code: 'BR', name: 'Bihar' },
  { code: 'CH', name: 'Chandigarh' },
  { code: 'CG', name: 'Chhattisgarh' },
  { code: 'DH', name: 'Dadra and Nagar Haveli and Daman and Diu' },
  { code: 'DL', name: 'Delhi' },
  { code: 'GA', name: 'Goa' },
  { code: 'GJ', name: 'Gujarat' },
  { code: 'HR', name: 'Haryana' },
  { code: 'HP', name: 'Himachal Pradesh' },
  { code: 'JK', name: 'Jammu and Kashmir' },
  { code: 'JH', name: 'Jharkhand' },
  { code: 'KA', name: 'Karnataka' },
  { code: 'KL', name: 'Kerala' },
  { code: 'LA', name: 'Ladakh' },
  { code: 'LD', name: 'Lakshadweep' },
  { code: 'MP', name: 'Madhya Pradesh' },
  { code: 'MH', name: 'Maharashtra' },
  { code: 'MN', name: 'Manipur' },
  { code: 'ML', name: 'Meghalaya' },
  { code: 'MZ', name: 'Mizoram' },
  { code: 'NL', name: 'Nagaland' },
  { code: 'OR', name: 'Odisha' },
  { code: 'PY', name: 'Puducherry' },
  { code: 'PB', name: 'Punjab' },
  { code: 'RJ', name: 'Rajasthan' },
  { code: 'SK', name: 'Sikkim' },
  { code: 'TN', name: 'Tamil Nadu' },
  { code: 'TS', name: 'Telangana' },
  { code: 'TR', name: 'Tripura' },
  { code: 'UP', name: 'Uttar Pradesh' },
  { code: 'UK', name: 'Uttarakhand' },
  { code: 'WB', name: 'West Bengal' },
];

const detailsCache: Record<string, CountryDetails> = {
  IN: {
    ...DEFAULT_COUNTRIES[0],
    phone_placeholder: '98765 43210',
    postal_placeholder: '6-digit PIN code',
    subdivisions: INDIA_SUBDIVISIONS,
  },
};

class AddressMetadataService {
  private countriesCache: CountrySummary[] | null = null;

  async getCountries(): Promise<CountrySummary[]> {
    if (this.countriesCache) {
      return this.countriesCache;
    }

    try {
      const res = await apiClient.get('/address_metadata');
      if (res.data?.success && Array.isArray(res.data.data)) {
        this.countriesCache = res.data.data;
        return res.data.data;
      }
    } catch {
      // Gracefully fall back to local offline definitions
    }

    this.countriesCache = DEFAULT_COUNTRIES;
    return DEFAULT_COUNTRIES;
  }

  async getCountryDetails(countryCode: string): Promise<CountryDetails> {
    const code = (countryCode || 'IN').toUpperCase();
    if (detailsCache[code]) {
      return detailsCache[code];
    }

    try {
      const res = await apiClient.get(`/address_metadata/${code}`);
      if (res.data?.success && res.data.data) {
        detailsCache[code] = res.data.data;
        return detailsCache[code];
      }
    } catch {
      // Gracefully fall back
    }

    const fallbackSummary = (this.countriesCache || DEFAULT_COUNTRIES).find(c => c.code === code) || {
      code,
      name: code,
      phone_code: '+1',
      postal_label: 'Postal Code',
      postal_required: false,
      subdivision_type: 'region',
      subdivision_label: 'State / Province / Region',
      subdivision_required: false,
      delivery_supported: false,
    };

    const details: CountryDetails = {
      ...fallbackSummary,
      phone_placeholder: 'Phone number',
      postal_placeholder: 'Postal code',
      subdivisions: code === 'IN' ? INDIA_SUBDIVISIONS : [],
    };

    detailsCache[code] = details;
    return details;
  }

  async getCities(countryCode: string, state?: string): Promise<string[]> {
    try {
      const params: Record<string, string> = { country: countryCode || 'IN' };
      if (state) params.state = state;
      const res = await apiClient.get('/address_metadata/cities', { params });
      if (res.data?.success && Array.isArray(res.data.data)) {
        return res.data.data;
      }
    } catch {
      // Return empty suggestions on network error (manual input continues to work seamlessly)
    }
    return [];
  }

  /**
   * Advisory PIN-to-state check (India Post directory). Never blocks checkout and never changes
   * the selected state; resolves to null on any error so the form keeps working offline.
   */
  /** The state and city to fill into an empty address form for a PIN; null when unavailable. */
  async lookupPin(countryCode: string, pin: string): Promise<PinPlace | null> {
    try {
      const res = await apiClient.get('/address_metadata/pin_lookup', { params: { country: countryCode || 'IN', pin } });
      if (res.data?.success && res.data.data) return res.data.data as PinPlace;
    } catch {
      // Only a convenience: the customer types the address themselves
    }
    return null;
  }

  /** The delivery estimate for a PIN; null when it couldn't be fetched. */
  async deliveryEstimate(pin: string): Promise<DeliveryEstimate | null> {
    try {
      const res = await apiClient.get('/address_metadata/delivery_estimate', { params: { pin } });
      if (res.data?.success && res.data.data) return res.data.data as DeliveryEstimate;
    } catch {
      // The product page works without it
    }
    return null;
  }

  async checkPinState(countryCode: string, pin: string, state: string): Promise<PinStateCheck | null> {
    try {
      const res = await apiClient.get('/address_metadata/pin_check', {
        params: { country: countryCode || 'IN', pin, state },
      });
      if (res.data?.success && res.data.data) return res.data.data as PinStateCheck;
    } catch {
      // Advisory only: ignore failures
    }
    return null;
  }

  validatePhone(countryCode: string, phone: string): { valid: boolean; error?: string } {
    const code = (countryCode || 'IN').toUpperCase();
    const clean = phone.trim();
    if (!clean) {
      return { valid: false, error: 'Phone number is required' };
    }

    if (code === 'IN') {
      const digits = clean.replace(/\D/g, '');
      const mobileDigits = clean.startsWith('+91') ? digits.slice(2) : digits;
      if (!/^[6-9]\d{9}$/.test(mobileDigits)) {
        return { valid: false, error: 'Phone number must be a valid 10-digit Indian mobile number' };
      }
      return { valid: true };
    }

    const digitsOnly = clean.replace(/\D/g, '');
    if (digitsOnly.length < 7 || digitsOnly.length > 15) {
      return { valid: false, error: 'Phone number must be between 7 and 15 digits' };
    }
    return { valid: true };
  }

  validatePostalCode(countryCode: string, postalCode: string, required: boolean): { valid: boolean; error?: string } {
    const code = (countryCode || 'IN').toUpperCase();
    const clean = postalCode.trim();

    if (!clean) {
      if (required) {
        return { valid: false, error: `${code === 'IN' ? 'PIN code' : 'Postal code'} is required` };
      }
      return { valid: true };
    }

    if (code === 'IN') {
      if (!/^[1-9]\d{5}$/.test(clean)) {
        return { valid: false, error: 'PIN code must be a valid 6-digit Indian postal code' };
      }
      return { valid: true };
    }

    if (code === 'US' && !/^\d{5}(-\d{4})?$/.test(clean)) {
      return { valid: false, error: 'ZIP code must be a valid 5-digit or 9-digit US ZIP code' };
    }

    if (code === 'CA' && !/^[A-Za-z]\d[A-Za-z][ -]?\d[A-Za-z]\d$/.test(clean)) {
      return { valid: false, error: 'Postal code must be a valid Canadian postal code (e.g., A1A 1A1)' };
    }

    if (code === 'GB' && !/^[A-Za-z]{1,2}\d[A-Za-z\d]? ?\d[A-Za-z]{2}$/.test(clean)) {
      return { valid: false, error: 'Postcode must be a valid UK postcode' };
    }

    if (clean.length < 2 || clean.length > 12) {
      return { valid: false, error: 'Postal code must be between 2 and 12 characters' };
    }

    return { valid: true };
  }

  async autocompleteAddress(query: string, country = 'IN'): Promise<AutocompleteSuggestion[]> {
    if (!query || query.trim().length < 2) return [];
    try {
      const res = await apiClient.get<{ success?: boolean; data?: AutocompleteSuggestion[] }>('/address_metadata/autocomplete', {
        params: { q: query.trim(), country: (country || 'IN').toUpperCase() },
      });
      if (res.data?.success && Array.isArray(res.data.data)) {
        return res.data.data;
      }
    } catch (e) {
      console.warn('Address autocomplete error, continuing fail-open', e);
    }
    return [];
  }

  async validateAddress(address: Record<string, unknown>): Promise<AddressValidationResult | null> {
    try {
      const res = await apiClient.post<{ success?: boolean; data?: AddressValidationResult }>('/address_metadata/validate', { address });
      if (res.data?.success && res.data.data) {
        return res.data.data;
      }
    } catch (e) {
      console.warn('Address intelligence validation error, continuing fail-open', e);
    }
    return null;
  }
}

export const addressMetadataService = new AddressMetadataService();
