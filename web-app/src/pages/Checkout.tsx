import { useEffect, useState } from 'react';
import { useCart } from '../contexts/useCart';
import { Link, useNavigate } from 'react-router';
import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import { toast } from 'react-toastify/unstyled';
import {
  Truck, User, Mail, Home,
  CheckCircle2, ArrowRight, ArrowLeft, Sparkles,
  AlertTriangle, Plus, Banknote, CreditCard
} from 'lucide-react';
import { ROUTES } from '../config/routes.constants';
import Input from '../components/ui/Input';
import CountrySelector from '../components/ui/CountrySelector';
import { getFlagEmoji } from '../utils/flags';
import CityAutocomplete from '../components/ui/CityAutocomplete';
import { includedGstNote } from '../utils/tax';
import { formatMoney, formatPaise, paiseToDecimal } from '../lib/money';
import { contactForQuote, summaryLines as summaryLinesOf, type CheckoutStep } from '../lib/checkout';
import { useShippingForm } from '../hooks/useShippingForm';
import { useOrderQuote } from '../hooks/useOrderQuote';
import { usePlaceOrder } from '../hooks/usePlaceOrder';

export default function Checkout() {
  const [currentStep, setCurrentStep] = useState<CheckoutStep>('shipping');

  const steps = [
    { id: 'shipping' as CheckoutStep, label: 'Shipping', icon: Truck },
    { id: 'review' as CheckoutStep, label: 'Review', icon: CheckCircle2 },
  ];

  const { items, cart } = useCart();
  const { user } = useAuth();
  const { config: storefront } = useStorefront();
  const navigate = useNavigate();

  useEffect(() => {
    if (items.some(i => i.is_available === false) || cart?.has_unavailable_items) {
      toast.error('One or more items in your cart are no longer available. Please review your cart.');
      navigate(ROUTES.CART);
    }
  }, [items, cart, navigate]);

  const shipping = useShippingForm();
  const {
    shippingInfo, setShippingInfo, fieldErrors, setFieldErrors, savedAddresses, selectedAddressId, useNewAddress,
    saveAddress, setSaveAddress, countryDetails, pinStateCheck, handleSelectSavedAddress, handleChooseNewAddress,
    checkField, validateShipping, handleCountryChange, handleStateChange,
  } = shipping;
  const quote = useOrderQuote({ shippingInfo, addressId: shipping.addressId });
  const {
    authoritativeQuote, paymentMethod, setPaymentMethod, couponCode, couponInput, setCouponInput, couponError,
    applyingCoupon, priceChangeNotice, setPriceChangeNotice, validatingQuote, applyCoupon, subtotalShownPaise,
    shippingPaise, taxPaise, discountPaise, totalPaise, taxIsInclusive,
  } = quote;
  const { placingOrder, handlePlaceOrder } = usePlaceOrder({ shipping, quote, onShippingNeeded: () => setCurrentStep('shipping') });

  const getCurrentStepIndex = () => steps.findIndex(s => s.id === currentStep);

  const pinStateNotice = pinStateCheck?.status === 'mismatch' ? (
    <div
      role="status"
      data-testid="pin-state-notice"
      className="mt-3 flex items-start gap-2 rounded-lg border border-amber-200 bg-amber-50 px-3 py-2 text-xs text-amber-900"
    >
      <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0 text-amber-600" />
      <span>
        India Post lists PIN {pinStateCheck.pin} under {pinStateCheck.expected_states.join(' / ')}, but you selected{' '}
        {pinStateCheck.selected_state || shippingInfo.state}. Please check your state: it decides the GST shown on
        your invoice. If it&apos;s correct, you can continue.
      </span>
    </div>
  ) : null;

  const renderStepActions = (sidebar = false) => {
    const wrapperClass = sidebar
      ? 'flex flex-col gap-3 border-t border-gray-100 px-6 py-5'
      : 'flex justify-between pt-2';

    if (currentStep === 'shipping') {
      return (
        <div className={wrapperClass}>
          <Link to={ROUTES.CART} className={sidebar ? 'block order-1' : ''}>
            <button
              type="button"
              className={`inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors ${sidebar
                ? 'w-full px-5 py-3 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                : 'px-5 py-2.5 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                }`}
            >
              <ArrowLeft className="w-4 h-4" /> Back to Cart
            </button>
          </Link>
          <button
            type="submit"
            form="checkout-shipping-form"
            disabled={validatingQuote}
            className={`inline-flex items-center justify-center gap-2 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold transition-colors shadow-sm shadow-indigo-200 disabled:opacity-70 disabled:cursor-not-allowed ${sidebar ? 'order-2 w-full px-6 py-3' : 'px-6 py-2.5'
              }`}
          >
            {validatingQuote ? (
              <>
                <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                  <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                  <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
                </svg>
                Verifying Prices…
              </>
            ) : (
              <>Review Order <ArrowRight className="w-4 h-4" /></>
            )}
          </button>
        </div>
      );
    }

    return (
      <div className={wrapperClass}>
        <button
          type="button"
          onClick={() => setCurrentStep('shipping')}
          className={`inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors ${sidebar
            ? 'order-1 w-full px-5 py-3 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
            : 'px-5 py-2.5 bg-white border border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
            }`}
        >
          <ArrowLeft className="w-4 h-4" /> Back
        </button>
        <button
          type="button"
          onClick={handlePlaceOrder}
          disabled={placingOrder || Boolean(priceChangeNotice && !priceChangeNotice.acknowledged)}
          className={`inline-flex items-center justify-center gap-2 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold transition-colors shadow-sm shadow-indigo-200 disabled:opacity-70 disabled:cursor-not-allowed ${sidebar ? 'order-2 w-full px-8 py-3' : 'px-8 py-3'
            }`}
        >
          {placingOrder ? (
            <>
              <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
              </svg>
              Placing Order…
            </>
          ) : (
            <>Place Order <CheckCircle2 className="w-4 h-4" /></>
          )}
        </button>
      </div>
    );
  };

  const handleShippingSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (items.some(i => i.is_available === false) || cart?.has_unavailable_items) {
      toast.error('One or more items in your cart are no longer available. Please review your cart.');
      navigate(ROUTES.CART);
      return;
    }

    if (!validateShipping()) {
      return;
    }

    const contact = contactForQuote(shippingInfo);
    setShippingInfo((current) => ({
      ...current,
      zipCode: contact.zipCode,
      phone: contact.phone,
    }));

    const result = await quote.reviewQuote(contact);
    if (result.status === 'ready') {
      setCurrentStep('review');
    } else if (result.status === 'unserviceable') {
      setFieldErrors(prev => ({ ...prev, zipCode: result.message }));
    }
  };

  // The sidebar's lines: the server's priced lines once quoted, else the cart's.
  const summaryLines = summaryLinesOf(authoritativeQuote, items);

  return (
    <div className="min-h-screen bg-gray-50">

      {/* ── Hero ── */}
      <div className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
        <div className="absolute -top-24 -right-24 w-80 h-80 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
        <div
          className="absolute inset-0 opacity-[0.04] pointer-events-none"
          style={{
            backgroundImage:
              'linear-gradient(rgba(255,255,255,0.5) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.5) 1px, transparent 1px)',
            backgroundSize: '48px 48px',
          }}
        />
        <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-10 lg:py-14">
          <div className="inline-flex items-center gap-2 px-3 py-1.5 bg-white/10 backdrop-blur-sm border border-white/10 rounded-full mb-4 shadow-sm">
            <Sparkles className="w-3.5 h-3.5 text-primary-300" />
            <span className="text-xs font-bold tracking-wider uppercase text-primary-200">Secure Checkout</span>
          </div>
          <h1 className="text-3xl sm:text-4xl md:text-5xl font-display font-bold tracking-tight text-white">Checkout</h1>
          <p className="text-primary-100/80 mt-2 font-medium">Complete your purchase securely</p>
        </div>
      </div>

      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-8">

        {/* ── Step Indicator ── */}
        <div className="mb-10">
          <div className="flex items-center justify-center">
            {steps.map((step, index) => {
              const StepIcon = step.icon;
              const isActive = step.id === currentStep;
              const isCompleted = getCurrentStepIndex() > index;
              return (
                <div key={step.id} className="flex items-center">
                  <div className="flex flex-col items-center">
                    <div
                      className={`w-11 h-11 rounded-full flex items-center justify-center transition-all ${isCompleted
                        ? 'bg-emerald-500 text-white shadow-md shadow-emerald-100'
                        : isActive
                          ? 'bg-indigo-600 text-white shadow-md shadow-indigo-200'
                          : 'bg-gray-200 text-gray-400'
                        }`}
                    >
                      {isCompleted ? (
                        <CheckCircle2 className="w-5 h-5" />
                      ) : (
                        <StepIcon className="w-5 h-5" />
                      )}
                    </div>
                    <span
                      className={`mt-2 text-xs font-bold ${isActive ? 'text-indigo-600' : isCompleted ? 'text-emerald-600' : 'text-gray-400'
                        }`}
                    >
                      {step.label}
                    </span>
                  </div>
                  {index < steps.length - 1 && (
                    <div
                      className={`w-16 sm:w-24 h-1 mx-3 rounded-full transition-all ${isCompleted ? 'bg-emerald-400' : 'bg-gray-200'
                        }`}
                    />
                  )}
                </div>
              );
            })}
          </div>
        </div>

        <div className="grid lg:grid-cols-12 gap-8 lg:gap-12">

          {/* ── Main Content ── */}
          <div className="lg:col-span-8">

            {/* Shipping */}
            {currentStep === 'shipping' && (
              <div className="bg-white border border-gray-100 rounded-2xl shadow-sm overflow-hidden">
                <div className="flex items-center gap-3 px-6 py-5 border-b border-gray-100">
                  <div className="w-9 h-9 bg-indigo-50 rounded-xl flex items-center justify-center">
                    <Truck className="w-4 h-4 text-indigo-600" />
                  </div>
                  <div>
                    <h2 className="text-lg font-bold text-gray-900">Shipping Information</h2>
                    <p className="text-xs text-gray-400">Where should we deliver your order?</p>
                  </div>
                </div>

                <div className="px-6 py-6 space-y-6">
                  {/* Saved Address Selector for Logged In Users */}
                  {user && savedAddresses.length > 0 && (
                    <div className="space-y-3 pb-6 border-b border-gray-100">
                      <div className="flex items-center justify-between">
                        <label className="text-xs font-bold text-gray-700 uppercase tracking-wider">
                          Saved Delivery Addresses
                        </label>
                        {!useNewAddress ? (
                          <button
                            type="button"
                            onClick={handleChooseNewAddress}
                            className="inline-flex items-center gap-1 text-xs text-indigo-600 hover:text-indigo-700 font-semibold"
                          >
                            <Plus className="w-3.5 h-3.5" /> Enter a new address
                          </button>
                        ) : (
                          <button
                            type="button"
                            onClick={() => {
                              const def = savedAddresses.find(a => a.is_default) || savedAddresses[0];
                              handleSelectSavedAddress(def);
                            }}
                            className="text-xs text-indigo-600 hover:text-indigo-700 font-semibold"
                          >
                            Use a saved address
                          </button>
                        )}
                      </div>

                      {!useNewAddress && (
                        <div className="grid sm:grid-cols-2 gap-3">
                          {savedAddresses.map((addr) => {
                            const isSelected = selectedAddressId === addr.id;
                            const isDeliveryAllowed = addr.country.toUpperCase() === 'IN';
                            return (
                              <div
                                key={addr.id}
                                onClick={() => handleSelectSavedAddress(addr)}
                                className={`p-4 rounded-xl border text-left cursor-pointer transition-all ${
                                  isSelected
                                    ? 'border-indigo-600 bg-indigo-50/40 shadow-sm ring-1 ring-indigo-600'
                                    : 'border-gray-200 hover:border-gray-300 bg-white'
                                }`}
                              >
                                <div className="flex items-start justify-between gap-2 mb-1.5">
                                  <div className="flex items-center gap-1.5 truncate">
                                    <span className="text-base" role="img" aria-label={addr.country}>
                                      {getFlagEmoji(addr.country)}
                                    </span>
                                    <span className="font-bold text-sm text-gray-900 truncate">
                                      {addr.full_name}
                                    </span>
                                  </div>
                                  {addr.is_default && (
                                    <span className="px-1.5 py-0.5 rounded text-[10px] font-bold uppercase bg-indigo-100 text-indigo-700">
                                      Default
                                    </span>
                                  )}
                                </div>
                                <p className="text-xs text-gray-600 truncate">{addr.address_line_1}</p>
                                <p className="text-xs text-gray-600 truncate">
                                  {[addr.city, addr.state].filter(Boolean).join(', ')} {addr.postal_code}
                                </p>
                                <p className="text-xs text-gray-500 mt-1 font-mono">{addr.phone_number}</p>
                                {!isDeliveryAllowed && (
                                  <div className="mt-2 inline-flex items-center gap-1 text-[11px] font-medium text-amber-700 bg-amber-50 px-2 py-0.5 rounded">
                                    <AlertTriangle className="w-3 h-3 text-amber-600" /> Shipping not available to {addr.country}
                                  </div>
                                )}
                              </div>
                            );
                          })}
                        </div>
                      )}
                    </div>
                  )}

                  {/* Form: shown if guest, no saved addresses, or user selected 'Enter a new address' */}
                  {(!user || savedAddresses.length === 0 || useNewAddress) && (
                    <form id="checkout-shipping-form" onSubmit={handleShippingSubmit} className="space-y-5">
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
                          <div className="flex rounded-xl shadow-sm">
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
                              className={`w-full rounded-r-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-none focus:ring-2 ${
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
                            className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-none focus:ring-2 ${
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
                                className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-none focus:ring-2 focus:ring-primary-500 ${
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
                                className={`w-full rounded-xl border bg-white px-3.5 py-2.5 text-sm text-neutral-900 transition-all focus:outline-none focus:ring-2 focus:ring-primary-500 ${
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
                      {pinStateNotice}

                      {user && (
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
                        {renderStepActions()}
                      </div>
                    </form>
                  )}

                  {/* If user is using an existing selected saved address, show form submit hook */}
                  {user && savedAddresses.length > 0 && !useNewAddress && (
                    <form id="checkout-shipping-form" onSubmit={handleShippingSubmit}>
                      <div className="lg:hidden">
                        {renderStepActions()}
                      </div>
                    </form>
                  )}
                </div>
              </div>
            )}

            {/* Review */}
            {currentStep === 'review' && (
              <div className="space-y-4">
                {/* Price Change Warning & Acceptance Banner */}
                {priceChangeNotice && !priceChangeNotice.acknowledged && (priceChangeNotice.newTotalPaise > 0 || subtotalShownPaise === 0 || discountPaise >= subtotalShownPaise) && (
                  <div className="bg-amber-50 border-2 border-amber-300 rounded-2xl p-5 shadow-sm text-amber-950">
                    <div className="flex items-start gap-3.5">
                      <div className="w-9 h-9 rounded-xl bg-amber-200 text-amber-800 flex items-center justify-center flex-shrink-0 mt-0.5">
                        <Sparkles className="w-5 h-5" />
                      </div>
                      <div className="flex-1">
                        <h4 className="font-bold text-sm text-amber-950">Notice: Item Pricing Has Changed</h4>
                        <p className="text-xs text-amber-900 mt-1 leading-relaxed">
                          The catalog price for one or more items changed after being added to your cart. 
                          Your previous estimated total was <strong>{formatPaise(priceChangeNotice.oldTotalPaise)}</strong>. 
                          The authoritative store total is now <strong>{formatPaise(priceChangeNotice.newTotalPaise)}</strong>.
                        </p>
                        <button
                          type="button"
                          onClick={() => setPriceChangeNotice(prev => prev ? { ...prev, acknowledged: true } : null)}
                          className="mt-3.5 px-4 py-2 bg-amber-600 hover:bg-amber-700 text-white font-bold text-xs rounded-xl shadow-sm transition-all"
                        >
                          I understand and accept the updated total of {formatPaise(priceChangeNotice.newTotalPaise)}
                        </button>
                      </div>
                    </div>
                  </div>
                )}

                {priceChangeNotice?.acknowledged && (
                  <div className="p-3.5 bg-emerald-50 border border-emerald-200 rounded-xl text-emerald-800 text-xs flex items-center gap-2.5">
                    <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
                    <span>Updated total of <strong>{formatPaise(priceChangeNotice.newTotalPaise)}</strong> has been reviewed and accepted.</span>
                  </div>
                )}

                <div className="bg-white border border-gray-100 rounded-2xl shadow-sm overflow-hidden">
                  <div className="flex items-center gap-3 px-6 py-5 border-b border-gray-100">
                    <div className="w-9 h-9 bg-indigo-50 rounded-xl flex items-center justify-center">
                      <CheckCircle2 className="w-4 h-4 text-indigo-600" />
                    </div>
                    <div>
                      <h2 className="text-lg font-bold text-gray-900">Review Your Order</h2>
                      <p className="text-xs text-gray-400">Verify details before placing your order</p>
                    </div>
                  </div>

                  <div className="px-6 py-5 space-y-5">
                    {/* Shipping */}
                    <div>
                      <div className="flex items-center justify-between mb-2">
                        <h3 className="text-sm font-bold text-gray-900">Shipping Address</h3>
                        <button
                          type="button"
                          onClick={() => {
                            setPriceChangeNotice(null);
                            setCurrentStep('shipping');
                          }}
                          className="text-xs text-indigo-600 hover:text-indigo-700 font-bold"
                        >
                          Edit
                        </button>
                      </div>
                      <div className="bg-gray-50 rounded-xl p-4 space-y-1.5 text-sm text-gray-600">
                        <div className="flex items-center gap-2 mb-1">
                          <span className="text-base" role="img" aria-label={shippingInfo.country}>
                            {getFlagEmoji(shippingInfo.country)}
                          </span>
                          <span className="font-semibold text-gray-900">{shippingInfo.fullName}</span>
                          <span className="text-xs text-gray-500 font-mono">({shippingInfo.country.toUpperCase()})</span>
                        </div>
                        <p>{shippingInfo.address}</p>
                        <p>{[shippingInfo.city, shippingInfo.state].filter(Boolean).join(', ')} {shippingInfo.zipCode}</p>
                        <p>{shippingInfo.email} · {shippingInfo.phone}</p>
                        {pinStateNotice}
                        {countryDetails && !countryDetails.delivery_supported && (
                          <div className="mt-2 inline-flex items-center gap-1.5 text-xs font-semibold text-amber-800 bg-amber-50 px-2.5 py-1 rounded-lg border border-amber-200">
                            <AlertTriangle className="w-3.5 h-3.5 text-amber-600" />
                            Delivery to {countryDetails.name} is currently unavailable.
                          </div>
                        )}
                      </div>
                    </div>

                    {/* Payment */}
                    <fieldset>
                      <legend className="text-sm font-bold text-gray-900 mb-2">Payment</legend>
                      <div className="grid gap-3 sm:grid-cols-2">
                        <label className={`flex cursor-pointer items-start gap-3 rounded-xl border p-4 transition-colors ${paymentMethod === 'online' ? 'border-indigo-500 bg-indigo-50/60 ring-1 ring-indigo-500' : 'border-gray-200 hover:border-indigo-300'}`}>
                          <input
                            type="radio"
                            name="payment_method"
                            value="online"
                            checked={paymentMethod === 'online'}
                            onChange={() => setPaymentMethod('online')}
                            className="mt-1 accent-indigo-600"
                          />
                          <span>
                            <span className="flex items-center gap-1.5 text-sm font-semibold text-gray-900">
                              <CreditCard className="w-4 h-4 text-indigo-600" /> Pay online
                            </span>
                            <span className="block text-xs text-gray-500 mt-0.5">UPI, cards, net banking or wallets, through Razorpay</span>
                          </span>
                        </label>
                        {storefront?.policies?.cash_on_delivery && (
                          <label
                            className={`flex items-start gap-3 rounded-xl border p-4 transition-colors ${
                              !authoritativeQuote?.cash_on_delivery?.available
                                ? 'cursor-not-allowed border-gray-200 bg-gray-50 opacity-70'
                                : paymentMethod === 'cash_on_delivery'
                                  ? 'cursor-pointer border-indigo-500 bg-indigo-50/60 ring-1 ring-indigo-500'
                                  : 'cursor-pointer border-gray-200 hover:border-indigo-300'
                            }`}
                          >
                            <input
                              type="radio"
                              name="payment_method"
                              value="cash_on_delivery"
                              checked={paymentMethod === 'cash_on_delivery'}
                              disabled={!authoritativeQuote?.cash_on_delivery?.available}
                              onChange={() => setPaymentMethod('cash_on_delivery')}
                              className="mt-1 accent-indigo-600"
                            />
                            <span>
                              <span className="flex items-center gap-1.5 text-sm font-semibold text-gray-900">
                                <Banknote className="w-4 h-4 text-emerald-600" /> Cash on delivery
                              </span>
                              <span className="block text-xs text-gray-500 mt-0.5">
                                {authoritativeQuote?.cash_on_delivery?.available
                                  ? `Pay ${formatPaise(totalPaise, { showPaise: true })} in cash to the courier when it arrives`
                                  : authoritativeQuote?.cash_on_delivery?.reason || 'Not available for this order'}
                              </span>
                            </span>
                          </label>
                        )}
                      </div>
                    </fieldset>
                  </div>
                </div>

                <div className="lg:hidden">
                  {renderStepActions()}
                </div>
              </div>
            )}
          </div>

          {/* ── Order Summary Sidebar ── */}
          <div className="lg:col-span-4 block mt-8 lg:mt-0">
            <div className="bg-white border border-gray-100 rounded-2xl shadow-sm overflow-hidden sticky top-24">
              <div className="px-6 py-5 border-b border-gray-100">
                <h3 className="text-base font-bold text-gray-900">Order Summary</h3>
                <p className="text-xs text-gray-400 mt-0.5">{items.length} item{items.length !== 1 ? 's' : ''}</p>
              </div>

              <div className="px-6 py-4 space-y-3 max-h-52 overflow-y-auto border-b border-gray-100">
                {summaryLines.map((item) => (
                  <div key={item.key} className="flex justify-between items-start gap-2">
                    <div className="flex-1 min-w-0">
                      <p className="text-sm font-semibold text-gray-900 truncate">{item.product_name}</p>
                      <p className="text-xs text-gray-400">
                        Qty: {item.quantity}
                        {item.variant_name ? ` · ${item.variant_name}` : ''}
                      </p>
                    </div>
                    <p className="text-sm font-bold text-gray-900 flex-shrink-0">{formatMoney(item.total)}</p>
                  </div>
                ))}
              </div>

              {currentStep === 'review' && authoritativeQuote && (
                <div className="px-6 py-4 border-b border-gray-100">
                  {!user ? (
                    <p className="text-sm text-gray-600">
                      Have a coupon?{' '}
                      <Link to={ROUTES.LOGIN} state={{ from: { pathname: ROUTES.CHECKOUT } }} className="font-semibold text-indigo-600 hover:underline">
                        Sign in
                      </Link>{' '}
                      to use it.
                    </p>
                  ) : couponCode ? (
                    <div className="flex items-center justify-between gap-2 text-sm">
                      <span className="text-emerald-700">
                        Coupon <span className="font-mono font-semibold">{couponCode}</span> applied
                      </span>
                      <button
                        type="button"
                        onClick={() => applyCoupon(null)}
                        disabled={applyingCoupon || placingOrder}
                        className="text-xs font-semibold text-gray-500 hover:text-red-600 disabled:opacity-50"
                      >
                        Remove
                      </button>
                    </div>
                  ) : (
                    <form
                      onSubmit={(e) => {
                        e.preventDefault();
                        const code = couponInput.trim().toUpperCase();
                        if (code) applyCoupon(code);
                      }}
                      className="flex gap-2"
                    >
                      <label htmlFor="checkout-coupon" className="sr-only">Coupon code</label>
                      <input
                        id="checkout-coupon"
                        value={couponInput}
                        onChange={(e) => setCouponInput(e.target.value)}
                        placeholder="Coupon code"
                        autoComplete="off"
                        className="flex-1 min-w-0 rounded-lg border border-gray-300 px-3 py-2 text-sm uppercase placeholder:normal-case"
                      />
                      <button
                        type="submit"
                        disabled={applyingCoupon || placingOrder || !couponInput.trim()}
                        className="rounded-lg bg-gray-900 px-4 py-2 text-sm font-semibold text-white disabled:opacity-50"
                      >
                        {applyingCoupon ? 'Applying…' : 'Apply'}
                      </button>
                    </form>
                  )}
                  {couponError && <p className="mt-2 text-xs text-red-600" role="alert">{couponError}</p>}
                </div>
              )}

              <div className="px-6 py-4 space-y-3 border-b border-gray-100">
                <div className="flex justify-between text-sm text-gray-600">
                  <span>Subtotal</span>
                  <span className="font-semibold text-gray-900">{formatPaise(subtotalShownPaise)}</span>
                </div>
                {discountPaise > 0 && (
                  <div className="flex justify-between text-sm text-emerald-700">
                    <span>Discount{couponCode ? ` (${couponCode})` : ''}</span>
                    <span className="font-semibold">−{formatPaise(discountPaise, { showPaise: true })}</span>
                  </div>
                )}
                <div className="flex justify-between items-start text-sm text-gray-600">
                  <div className="flex flex-col">
                    <span>{authoritativeQuote ? 'Shipping' : 'Shipping (estimate)'}</span>
                    {authoritativeQuote?.estimated_delivery_label && (
                      <span className="text-[11px] text-indigo-600 font-medium">
                        {authoritativeQuote.estimated_delivery_label}
                      </span>
                    )}
                  </div>
                  {shippingPaise === 0 ? (
                    <span className="text-emerald-600 font-bold text-xs px-2 py-0.5 bg-emerald-50 border border-emerald-200 rounded-full">FREE</span>
                  ) : (
                    <span className="font-semibold text-gray-900">{formatPaise(shippingPaise)}</span>
                  )}
                </div>
                {!taxIsInclusive && (
                  <div className="flex justify-between text-sm text-gray-600">
                    <span>{authoritativeQuote ? 'GST' : 'GST (estimate)'}</span>
                    <span className="font-semibold text-gray-900">{formatPaise(taxPaise, { showPaise: true })}</span>
                  </div>
                )}
              </div>

              <div className="px-6 py-4 border-b border-gray-100">
                <div className="flex justify-between items-center">
                  <span className="text-sm font-bold text-gray-900">Total</span>
                  <span className="text-2xl font-bold text-indigo-600">{formatPaise(totalPaise, { showPaise: true })}</span>
                </div>
                {taxIsInclusive && taxPaise > 0 && (
                  <p className="mt-1 text-right text-xs text-gray-500">{includedGstNote(paiseToDecimal(taxPaise))}</p>
                )}
              </div>

              <div className="px-6 py-4 space-y-3">
                <div className="flex items-start gap-2.5 p-3 bg-emerald-50 border border-emerald-100 rounded-xl">
                  <CheckCircle2 className="w-4 h-4 text-emerald-500 mt-0.5 flex-shrink-0" />
                  <div>
                    <p className="text-xs font-bold text-emerald-900">100% Secure Checkout</p>
                    <p className="text-xs text-emerald-600">
                      {paymentMethod === 'cash_on_delivery'
                        ? 'Nothing to pay now: the courier collects the total on delivery'
                        : 'Encrypted payment via RBI-regulated Razorpay'}
                    </p>
                  </div>
                </div>

                {/* Statutory Consumer Disclosures */}
                <div className="p-3 bg-neutral-50 border border-neutral-200/80 rounded-xl text-[11px] text-neutral-600 leading-relaxed space-y-1.5">
                  <p>
                    By clicking <strong>Place Order</strong>, you agree to our{' '}
                    <Link to={ROUTES.TERMS} target="_blank" className="text-indigo-600 underline font-medium">Terms</Link>,{' '}
                    <Link to={ROUTES.PRIVACY} target="_blank" className="text-indigo-600 underline font-medium">Privacy Policy</Link>,{' '}
                    <Link to={ROUTES.SHIPPING_POLICY} target="_blank" className="text-indigo-600 underline font-medium">Shipping Policy</Link>, and{' '}
                    <Link to={ROUTES.REFUND_POLICY} target="_blank" className="text-indigo-600 underline font-medium">Return Policy</Link>.
                  </p>
                  <p className="text-neutral-500">
                    Pre-dispatch cancellation available without fees. Delivered orders include a {storefront?.policies?.return_window_days ?? 14}-day return window.
                  </p>
                </div>
              </div>

              <div className="hidden lg:block">
                {renderStepActions(true)}
              </div>
            </div>
          </div>

        </div>
      </div>
    </div>
  );
}