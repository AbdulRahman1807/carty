import { useId } from 'react';
import { RotateCcw } from 'lucide-react';
import { useModalDialog } from '../../../hooks/useModalDialog';
import Button from '../../ui/Button';

interface Props {
  onCancel: () => void;
  onConfirm: () => void;
}

/** Asks the owner to confirm before the store is returned to draft. */
export default function UnpublishDialog({ onCancel, onConfirm }: Props) {
  const titleId = useId();
  const dialogRef = useModalDialog<HTMLDivElement>(true, onCancel);

  return (
    <div data-modal-layer className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-xs animate-fade-in">
      <div ref={dialogRef} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby={titleId} className="bg-white rounded-3xl p-6 sm:p-8 max-w-md w-full shadow-2xl space-y-4">
        <div className="w-12 h-12 bg-amber-100 rounded-2xl flex items-center justify-center text-amber-600">
          <RotateCcw className="w-6 h-6" />
        </div>
        <h3 id={titleId} className="text-xl font-bold text-neutral-900">Return Storefront to Draft?</h3>
        <p className="text-sm text-neutral-600 leading-relaxed">
          Returning your storefront to draft mode will immediately prevent public visitors from viewing your store or placing new orders.
          All existing orders, customers, and payment records remain completely preserved.
        </p>
        <div className="flex items-center justify-end gap-3 pt-4 border-t">
          <Button variant="outline" onClick={onCancel}>
            Cancel
          </Button>
          <Button
            onClick={onConfirm}
            className="bg-amber-600 hover:bg-amber-700 text-white"
          >
            Confirm Return to Draft
          </Button>
        </div>
      </div>
    </div>
  );
}
