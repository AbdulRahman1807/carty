import { useEffect, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useDebouncedValue } from './useDebouncedValue';
import { toast } from 'react-toastify/unstyled';
import { useAuth } from '../contexts/useAuth';
import {
  INITIAL_SHIPPING_INFO, savedAddressId, shippingErrors, shippingForNewAddress, shippingFromChosenAddress,
  shippingFromDefaultAddress, type FieldErrors, type ShippingInfo,
} from '../lib/checkout';
import { fillFromPin } from '../lib/pinFill';
import { addressMetadataService, type CountryDetails, type PinStateCheck } from '../services/addressMetadataService';
import { addressService, type Address } from '../services/addressService';

/**
 * Everything the shipping step holds: what the customer has typed, the problems found in it, their
 * saved addresses and which one is chosen, and what is looked up about the address as it is typed
 * (the country's rules, whether the PIN belongs to the state, the state and city a PIN gives).
 * The rules themselves are in lib/checkout.
 */
export function useShippingForm() {
  const { user } = useAuth();
  const [shippingInfo, setShippingInfo] = useState<ShippingInfo>(INITIAL_SHIPPING_INFO);
  const [savedAddresses, setSavedAddresses] = useState<Address[]>([]);
  const [addressesFailed, setAddressesFailed] = useState(false);
  // Counts the shopper's retries of the saved addresses.
  const [addressAttempt, setAddressAttempt] = useState(0);
  const [selectedAddressId, setSelectedAddressId] = useState<number | null>(null);
  const [useNewAddress, setUseNewAddress] = useState(false);
  // Save a newly typed address to the shopper's account when the order is placed.
  const [saveAddress, setSaveAddress] = useState(true);
  const [countryDetails, setCountryDetails] = useState<CountryDetails | null>(null);
  const [fieldErrors, setFieldErrors] = useState<FieldErrors>({});

  // Load country details whenever country changes
  useEffect(() => {
    let mounted = true;
    addressMetadataService.getCountryDetails(shippingInfo.country).then((details) => {
      if (mounted) setCountryDetails(details);
    });
    return () => {
      mounted = false;
    };
  }, [shippingInfo.country]);

  // Advisory PIN-to-state check: tells the customer when India Post lists their PIN under a
  // different state. It never blocks checkout or changes the state they selected (that state is
  // the GST place of supply on their invoice).
  const pinCountry = (shippingInfo.country || 'IN').toUpperCase();
  const pinToCheck = shippingInfo.zipCode.replace(/\s+/g, '');
  const stateToCheck = shippingInfo.state.trim();
  const typedPinState = pinCountry === 'IN' && /^[1-9]\d{5}$/.test(pinToCheck) && stateToCheck ? `${pinToCheck}|${stateToCheck}` : '';
  const checkedPinState = useDebouncedValue(typedPinState, 400);
  const { data: pinStateResult } = useQuery({
    queryKey: ['pin-state-check', checkedPinState],
    queryFn: () => {
      const [pin, state] = checkedPinState.split('|');
      return addressMetadataService.checkPinState('IN', pin, state);
    },
    enabled: checkedPinState !== '',
  });
  // Nothing to say while the PIN or state is still being typed.
  const pinStateCheck: PinStateCheck | null = typedPinState && typedPinState === checkedPinState ? pinStateResult ?? null : null;

  // Fills an empty state and city from the PIN (India Post's directory). A state the customer
  // chose is never changed, and the city is filled only when it belongs to that state.
  useEffect(() => {
    const country = (shippingInfo.country || 'IN').toUpperCase();
    const pin = shippingInfo.zipCode.replace(/\s+/g, '');
    if (country !== 'IN' || !/^[1-9]\d{5}$/.test(pin)) return;

    let active = true;
    const timer = setTimeout(() => {
      addressMetadataService.lookupPin(country, pin).then((place) => {
        if (!active || !place || place.status !== 'found') return;
        setShippingInfo((current) => {
          if (current.zipCode.replace(/\s+/g, '') !== pin) return current;
          const { state, city } = fillFromPin(current, place);
          return state === current.state && city === current.city ? current : { ...current, state, city };
        });
        setFieldErrors((errors) => ({ ...errors, ...(place.state ? { state: '' } : {}), ...(place.city ? { city: '' } : {}) }));
      });
    }, 300);
    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [shippingInfo.country, shippingInfo.zipCode]);

  // Load saved addresses for authenticated users
  useEffect(() => {
    if (!user) return;

    let active = true;
    // Without a saved address, the form starts with what the account already knows.
    const fillFromAccount = () => setShippingInfo((current) => ({
      ...current,
      fullName: current.fullName || user.name || '',
      email: current.email || user.email || '',
      phone: current.phone || user.phone || '',
    }));

    addressService.getAddresses('shipping').then((res) => {
      if (!res.success) throw new Error(res.message);
      if (!active) return;
      setAddressesFailed(false);
      if (res.data && res.data.length > 0) {
        setSavedAddresses(res.data);
        const defaultAddr = res.data.find(a => a.is_default) || res.data[0];
        setSelectedAddressId(defaultAddr.id);
        setUseNewAddress(false);
        setShippingInfo(shippingFromDefaultAddress(defaultAddr, user));
      } else {
        fillFromAccount();
      }
    }).catch(() => {
      if (!active) return;
      setAddressesFailed(true);
      fillFromAccount();
    });
    return () => {
      active = false;
    };
  }, [user, addressAttempt]);

  const retryAddresses = () => {
    setAddressesFailed(false);
    setAddressAttempt((attempt) => attempt + 1);
  };

  const handleSelectSavedAddress = (addr: Address) => {
    setSelectedAddressId(addr.id);
    setUseNewAddress(false);
    setShippingInfo(shippingFromChosenAddress(addr, user?.email, shippingInfo.email));
    setFieldErrors({});
  };

  const handleChooseNewAddress = () => {
    setSelectedAddressId(null);
    setUseNewAddress(true);
    setShippingInfo(shippingForNewAddress(user));
    setFieldErrors({});
  };

  // A field is checked as the shopper leaves it, so mistakes show while typing the address.
  const checkField = (field: string) => {
    const message = shippingErrors(shippingInfo, countryDetails)[field] ?? '';
    setFieldErrors(prev => (prev[field] === message ? prev : { ...prev, [field]: message }));
  };

  const validateShipping = (): boolean => {
    const errors = shippingErrors(shippingInfo, countryDetails);
    setFieldErrors(errors);

    const firstError = Object.values(errors)[0];
    if (firstError) {
      toast.error(firstError);
      return false;
    }

    return true;
  };

  const handleCountryChange = (countryCode: string) => {
    setShippingInfo((current) => ({
      ...current,
      country: countryCode,
      state: '',
      city: '',
      zipCode: '',
    }));
    setFieldErrors({});
  };

  const handleStateChange = (state: string) => {
    setShippingInfo((current) => ({
      ...current,
      state,
      city: '',
    }));
    if (fieldErrors.state) {
      setFieldErrors(prev => ({ ...prev, state: '' }));
    }
  };

  return {
    shippingInfo,
    setShippingInfo,
    fieldErrors,
    setFieldErrors,
    savedAddresses,
    addressesFailed,
    retryAddresses,
    selectedAddressId,
    useNewAddress,
    saveAddress,
    setSaveAddress,
    countryDetails,
    pinStateCheck,
    /** The saved address the order is for, undefined when one was typed. */
    addressId: savedAddressId(selectedAddressId, useNewAddress),
    handleSelectSavedAddress,
    handleChooseNewAddress,
    checkField,
    validateShipping,
    handleCountryChange,
    handleStateChange,
  };
}

/** What useShippingForm returns: the shipping step's state and what can be done to it. */
export type ShippingFormState = ReturnType<typeof useShippingForm>;
