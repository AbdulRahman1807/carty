import { ArrowRight, Mail, MapPin, Phone, Truck } from 'lucide-react';
import type { OrderDetail } from '../../lib/orderConfirmation';

/** Where the order goes and, once it ships, how to track it. */
export default function ShippingDetails({ order }: { order: OrderDetail }) {
  return (
    <>
      {/* Shipping Address Card */}
      <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-4">
        <div className="flex items-center gap-2 border-b border-neutral-100 pb-3">
          <Truck className="w-5 h-5 text-primary-600" />
          <h2 className="text-base font-bold text-neutral-900 font-['Outfit']">Shipping Address</h2>
        </div>

        {order.shipping_address ? (
          <div className="space-y-2 text-sm text-neutral-600">
            <p className="font-semibold text-neutral-900">
              {order.shipping_address.full_name || 'Customer'}
            </p>
            <p className="leading-relaxed">
              {order.shipping_address.address}
            </p>
            <p>
              {[order.shipping_address.city, order.shipping_address.state, order.shipping_address.zip_code]
                .filter(Boolean)
                .join(', ')}
            </p>
            {order.shipping_address.phone && (
              <p className="flex items-center gap-2 text-xs pt-2 border-t border-neutral-100 text-neutral-500">
                <Phone className="w-3.5 h-3.5 text-neutral-400" />
                <span>{order.shipping_address.phone}</span>
              </p>
            )}
            {order.shipping_address.email && (
              <p className="flex items-center gap-2 text-xs text-neutral-500">
                <Mail className="w-3.5 h-3.5 text-neutral-400" />
                <span>{order.shipping_address.email}</span>
              </p>
            )}
          </div>
        ) : (
          <p className="text-sm text-neutral-500 italic">No delivery address provided.</p>
        )}
      </div>

      {/* Tracking Card (if shipped) */}
      {(order.carrier_name || order.tracking_number) && (
        <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-3">
          <div className="flex items-center gap-2 border-b border-neutral-100 pb-3">
            <MapPin className="w-5 h-5 text-primary-600" />
            <h2 className="text-base font-bold text-neutral-900 font-['Outfit']">Shipment Tracking</h2>
          </div>
          <div className="space-y-1 text-sm">
            {order.carrier_name && (
              <p className="text-neutral-600">Carrier: <span className="font-semibold text-neutral-900">{order.carrier_name}</span></p>
            )}
            {order.tracking_number && (
              <p className="text-neutral-600 font-mono text-xs">Tracking: <span className="font-semibold text-neutral-900">{order.tracking_number}</span></p>
            )}
            {order.tracking_url && (
              <a
                href={order.tracking_url}
                target="_blank"
                rel="noopener noreferrer"
                className="inline-flex items-center gap-1 text-primary-600 hover:text-primary-700 text-xs font-semibold mt-2"
              >
                Track Package <ArrowRight className="w-3.5 h-3.5" />
              </a>
            )}
          </div>
        </div>
      )}
    </>
  );
}
