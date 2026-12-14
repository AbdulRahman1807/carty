import type { FormEvent, ReactNode } from 'react';
import { Truck } from 'lucide-react';
import type { ShippingFormState } from '../../hooks/useShippingForm';
import SavedAddresses from './SavedAddresses';
import ShippingForm from './ShippingForm';

/** The first step: where the order goes. A saved address to choose, or a form to fill in. */
export default function ShippingStep({ shipping, signedIn, onSubmit, actions }: {
  shipping: ShippingFormState;
  signedIn: boolean;
  onSubmit: (e: FormEvent) => void;
  /** The buttons shown below the form on small screens. */
  actions: ReactNode;
}) {
  const {
    savedAddresses, addressesFailed, retryAddresses, selectedAddressId, useNewAddress,
    handleSelectSavedAddress, handleChooseNewAddress,
  } = shipping;

  return (
    <div className="bg-white border border-gray-100 rounded-2xl shadow-xs overflow-hidden">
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
        {signedIn && addressesFailed && (
          <div role="alert" className="rounded-xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm text-rose-700">
            Your saved addresses couldn’t be loaded. You can enter the address below, or{' '}
            <button type="button" onClick={retryAddresses} className="font-bold underline">
              try again
            </button>
            .
          </div>
        )}

        {/* Saved Address Selector for Logged In Users */}
        {signedIn && savedAddresses.length > 0 && (
          <SavedAddresses
            addresses={savedAddresses}
            selectedAddressId={selectedAddressId}
            useNewAddress={useNewAddress}
            onSelect={handleSelectSavedAddress}
            onChooseNew={handleChooseNewAddress}
          />
        )}

        {/* Form: shown if guest, no saved addresses, or user selected 'Enter a new address' */}
        {(!signedIn || savedAddresses.length === 0 || useNewAddress) && (
          <ShippingForm shipping={shipping} signedIn={signedIn} onSubmit={onSubmit} actions={actions} />
        )}

        {/* If user is using an existing selected saved address, show form submit hook */}
        {signedIn && savedAddresses.length > 0 && !useNewAddress && (
          <form id="checkout-shipping-form" onSubmit={onSubmit}>
            <div className="lg:hidden">
              {actions}
            </div>
          </form>
        )}
      </div>
    </div>
  );
}
