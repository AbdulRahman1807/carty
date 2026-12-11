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
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-sm border border-neutral-200/80 mb-8">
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
            Last Updated: October 24, 2026 · Transparent logistics, dispatch timelines, and delivery coverage across India
          </p>
        </div>

        {/* Content Body */}
        <div className="bg-white rounded-3xl p-8 sm:p-10 shadow-sm border border-neutral-200/80 space-y-8 text-neutral-700 leading-relaxed text-sm">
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
            <p className="text-xs text-neutral-600">
              Deliveries to remote, high-altitude, or island territories (e.g. Andaman & Nicobar, Lakshadweep) may be subject to a nominal remote region carrier surcharge (₹100) itemized prior to purchase.
            </p>
          </section>

          {/* Section 2: Order Processing & Delivery Timelines */}
          <section className="space-y-3">
            <h2 className="text-base font-bold text-neutral-900 border-b border-neutral-100 pb-2 flex items-center gap-2">
              <Clock className="w-4 h-4 text-primary-600" />
              2. Order Processing & Estimated Delivery Timelines
            </h2>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4 text-xs">
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-neutral-900">Order Processing (Fulfillment)</h3>
                <p className="text-neutral-600">
                  Orders placed before 2:00 PM IST on business days are processed, quality-inspected, and packaged within <strong>1 to 2 business days</strong>. Orders placed on Sundays or public holidays are processed on the subsequent working day.
                </p>
              </div>
              <div className="p-4 rounded-xl bg-neutral-50 border border-neutral-200 space-y-1">
                <h3 className="font-bold text-neutral-900">Estimated Transit Time</h3>
                <p className="text-neutral-600">
                  Standard courier transit takes between <strong>3 to 7 business days</strong> depending on destination zone:
                </p>
                <ul className="list-disc pl-4 text-neutral-500 pt-1 space-y-0.5">
                  <li>Metro Cities (Delhi, Mumbai, Bengaluru, Chennai): 2–4 business days</li>
                  <li>Tier 2 & Tier 3 Regional Centers: 4–6 business days</li>
                  <li>Special & Remote Regions: 6–9 business days</li>
                </ul>
              </div>
            </div>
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
