import { Link } from 'react-router';
import { ChevronRight, FileText, ShoppingBag, Undo2, XCircle } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import Button from '../ui/Button';
import { formatMoney } from '../../lib/money';
import type { ConfirmationState, OrderDetail } from '../../lib/orderConfirmation';

interface Props {
  order: OrderDetail;
  state: ConfirmationState;
  isAuthenticated: boolean;
  /** The customer can ask to return items from here (not the store's own team). */
  canRequestReturn: boolean;
  onRequestReturn: () => void;
  /** A guest can cancel the order from here until it ships (a paid one is refunded). */
  canCancel: boolean;
  cancelling: boolean;
  onCancel: () => void;
  /** Which document is downloading: "invoice", or a credit note's id. */
  downloading: 'invoice' | number | null;
  onDownload: (target: 'invoice' | number) => void;
}

/** Shopping on, returns, order history, and the tax invoice and credit notes. */
export default function NextSteps({
  order, state, isAuthenticated, canRequestReturn, onRequestReturn, canCancel, cancelling, onCancel, downloading, onDownload,
}: Props) {
  const { isCancelled, isCashOnDelivery } = state;

  return (
    <div className="bg-white rounded-3xl p-6 border border-neutral-200/80 shadow-sm space-y-3">
      <h2 className="text-base font-bold text-neutral-900 font-['Outfit'] mb-3">Next Steps</h2>
      <div className="space-y-2">
        <Link to={ROUTES.PRODUCTS} className="block w-full">
          <Button variant="primary" size="md" className="w-full" leftIcon={<ShoppingBag className="w-4 h-4" />}>
            Continue Shopping
          </Button>
        </Link>

        {/* The delivered email sends customers here to return items. */}
        {canRequestReturn && (
          <Button
            variant="outline"
            size="md"
            onClick={onRequestReturn}
            className="w-full"
            leftIcon={<Undo2 className="w-4 h-4" />}
          >
            Request return
          </Button>
        )}

        {canCancel && (
          <Button
            variant="outline"
            size="md"
            onClick={onCancel}
            isLoading={cancelling}
            className="w-full text-red-600"
            leftIcon={<XCircle className="w-4 h-4" />}
          >
            Cancel Order
          </Button>
        )}

        {isAuthenticated && (
          <Link to={ROUTES.ORDERS} className="block w-full">
            <Button variant="outline" size="md" className="w-full" rightIcon={<ChevronRight className="w-4 h-4" />}>
              View Order History
            </Button>
          </Link>
        )}

        {order.invoice_number && (
          <Button
            variant="outline"
            size="md"
            onClick={() => onDownload('invoice')}
            isLoading={downloading === 'invoice'}
            disabled={downloading !== null}
            className="w-full"
            leftIcon={<FileText className="w-4 h-4" />}
          >
            Download tax invoice
          </Button>
        )}
        {!order.invoice_number && !isCancelled && (
          <p className="text-xs text-neutral-500 text-center">
            {isCashOnDelivery
              ? 'Your tax invoice is issued when the order ships.'
              : 'Your tax invoice is issued once the order is paid.'}
          </p>
        )}
        {(order.credit_notes ?? []).map((note) => (
          <Button
            key={note.id}
            variant="outline"
            size="md"
            onClick={() => onDownload(note.id)}
            isLoading={downloading === note.id}
            disabled={downloading !== null}
            className="w-full"
            leftIcon={<FileText className="w-4 h-4" />}
          >
            Credit note {note.credit_note_number} ({formatMoney(note.amount, { showPaise: true })})
          </Button>
        ))}
      </div>
    </div>
  );
}
