import { useStorefront } from '../../contexts/useStorefront';
import { Truck, MapPin, Clock, ShieldCheck, ArrowLeft } from 'lucide-react';
import { Link } from 'react-router';
import { ROUTES } from '../../config/routes.constants';
import { formatMoney } from '../../lib/money';
import { freeShippingThreshold as freeShippingFrom } from '../../lib/policies';

export default function ShippingPolicy() {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || 'Carty';
  const contact = storefront?.contact || {};
  const policies = storefront?.policies || {};
  const freeShippingThreshold = freeShippingFrom(policies);
  const shippingFlatRate = policies.shipping_flat_rate ?? 50;
  const remoteSurcharge = Number(policies.remote_surcharge ?? 0);
  const { standard_delivery_days: standardDelivery, remote_delivery_days: remoteDelivery } = policies;
  const offersCashOnDelivery = Boolean(policies.cash_on_delivery);
  const codLimit = policies.cod_max_order_value;

  return (
    <div className="min-h-screen bg-neutral-50 py-12 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto">
        {/* Navigation Breadcrumb */}
        <div className="mb-6">
          <Link
            to={ROUTES.HOME}
            className="inline-flex items-center gap-2 text-sm text-neutral-600 hover:text-primary-600 transition-colors font-medium"
          >
            <ArrowLeft className="w-4 h-4" /> Back to Store
          </Link>
        </div>

        {/* Header Banner */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-xs border border-neutral-200/80 mb-8">
          <div className="flex items-center gap-3 text-primary-600 mb-3">
            <div className="p-2.5 rounded-xl bg-primary-50 border border-primary-100">
              <Truck className="w-6 h-6 text-primary-600" />
            </div>
            <span className="text-xs font-bold uppercase tracking-wider text-primary-600">Fulfillment Standards</span>
          </div>
          <h1 className="text-3xl sm:text-4xl font-extrabold text-neutral-900 tracking-tight">
            Shipping & Delivery Policy
          </h1>
          <p className="mt-3 text-sm text-neutral-500">
            Last Updated: December 14, 2026 · Transparent logistics, dispatch timelines, and delivery coverage across India
          </p>
        </div>

        {/* Content Body */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-xs border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
          {/* Shipping Rates Highlight */}
          <div className={`grid grid-cols-1 gap-4 ${freeShippingThreshold !== null ? 'sm:grid-cols-2' : ''}`}>
            {freeShippingThreshold !== null && (
              <div className="p-5 rounded-2xl bg-emerald-50/70 border border-emerald-200 text-center">
                <span className="text-2xl font-black text-emerald-600 block">FREE SHIPPING</span>
                <span className="text-xs font-bold text-emerald-950 mt-1 block">Orders {formatMoney(freeShippingThreshold)} & Above</span>
                <p className="text-[11px] text-emerald-700 mt-0.5">Applied automatically at checkout</p>
              </div>
            )}
            <div className="p-5 rounded-2xl bg-neutral-50 border border-neutral-200 text-center">
              <span className="text-2xl font-black text-neutral-900 block">{formatMoney(shippingFlatRate)} Flat Rate</span>
              <span className="text-xs font-bold text-neutral-800 mt-1 block">
                {freeShippingThreshold !== null ? `Orders Below ${formatMoney(freeShippingThreshold)}` : 'All Orders'}
              </span>
              <p className="text-[11px] text-neutral-500 mt-0.5">Transparent rate across standard serviceable postal codes</p>
            </div>
          </div>

          {/* Section 1: Serviceable Areas */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <MapPin className="w-4 h-4 text-primary-600" />
              1. Geographic Delivery Coverage
            </h2>
            <p>
              {storeName} delivers across serviceable regions within the Republic of India. Delivery availability is validated in real time during checkout based on your 6-digit Indian Postal Identification Number (PIN code).
            </p>
            {remoteSurcharge > 0 && (
              <p className="text-xs text-neutral-600">
                Deliveries to the Andaman and Nicobar Islands, Ladakh and Lakshadweep carry a remote-area surcharge of {formatMoney(remoteSurcharge)}, shown at checkout before you pay{freeShippingThreshold !== null ? '. Orders that qualify for free shipping don’t pay it' : ''}.
              </p>
            )}
          </section>

          {/* Section 2: Delivery Timelines */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Clock className="w-4 h-4 text-primary-600" />
              2. Estimated Delivery Timelines
            </h2>
            <ul className="list-disc pl-5 space-y-1 text-xs text-neutral-600">
              {standardDelivery && <li>Standard delivery: <strong>{standardDelivery}</strong>.</li>}
              {remoteDelivery && <li>Andaman and Nicobar Islands, Ladakh and Lakshadweep: <strong>{remoteDelivery}</strong>.</li>}
            </ul>
            <p className="text-xs text-neutral-600">
              The estimate for your PIN code is shown on product pages and at checkout. These are estimates, not guarantees.
            </p>
          </section>

          {/* Section 3: Live Order Tracking */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">
              3. Live Shipment Tracking
            </h2>
            <p className="text-xs text-neutral-600">
              As soon as your package is dispatched to our third-party logistics partner, your order status advances to <em>Shipped</em>. You will receive:
            </p>
            <ul className="list-disc pl-5 space-y-1 text-xs text-neutral-600">
              <li>Assigned courier partner name (e.g., Delhivery, BlueDart, Shiprocket).</li>
              <li>A unique airway bill / tracking number.</li>
              <li>A tracking link, also shown in your order history.</li>
            </ul>
          </section>

          {offersCashOnDelivery && (
            <section className="space-y-3">
              <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2">Cash on Delivery</h2>
              <p className="text-xs text-neutral-600">
                You can choose to pay the courier in cash when your parcel arrives, for deliveries in India
                {codLimit ? <> and orders up to {formatMoney(codLimit)}</> : null}. Your order is confirmed when you place it;
                please keep the order total ready, and a phone number on the delivery address so the courier can reach you. If
                a parcel can't be delivered or is refused, it comes back to us and the order is cancelled.
              </p>
            </section>
          )}

          {/* Section 4: Damaged or Missing Shipments */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <ShieldCheck className="w-4 h-4 text-primary-600" />
              4. Damaged or Tampered Shipments
            </h2>
            <p className="text-xs text-neutral-600">
              If the outer parcel appears significantly damaged, opened, or tampered with at the time of delivery, please refuse delivery from the courier executive and immediately notify our support desk. If damage is discovered upon opening, contact customer support within 48 hours of delivery with photos of the damaged packaging and product for prompt replacement or refund.
            </p>
          </section>

          {/* Contact Details */}
          <div className="p-4 rounded-2xl bg-neutral-50 border border-neutral-200 text-xs text-neutral-600 space-y-1">
            <p><strong>Shipping Support Desk:</strong> {contact.email || '[Configured Support Email]'}</p>
            <p><strong>Helpline:</strong> {contact.phone || '[Configured Customer Helpline]'} (Mon–Sat, 10:00 AM – 6:00 PM IST)</p>
          </div>
        </div>
      </div>
    </div>
  );
}
