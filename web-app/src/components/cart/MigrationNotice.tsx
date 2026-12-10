import type { MigrationNotice as Notice } from '../../contexts/useCart';

interface Props {
  notice: Notice;
  onRetry: () => void;
  onDiscard: () => void;
  onDismiss: () => void;
}

/** After sign-in: the guest cart's items that couldn't be added to the account's cart, and why. */
export default function MigrationNotice({ notice, onRetry, onDiscard, onDismiss }: Props) {
  return (
    <div className="bg-amber-50 border border-amber-200 rounded-3xl p-5 shadow-sm text-amber-900">
      <div className="flex items-start justify-between gap-4">
        <div className="flex-1">
          <h3 className="font-bold text-amber-950 text-base mb-1">
            Notice: Some items from your guest cart could not be added
          </h3>
          <p className="text-sm text-amber-800 mb-3">
            {notice.mergedCount > 0
              ? 'Some items were successfully merged, but the following could not be fulfilled:'
              : 'The following items from your previous guest session could not be fulfilled:'}
          </p>
          <ul className="space-y-1 text-sm bg-white/70 border border-amber-200/60 rounded-2xl p-3 mb-3">
            {notice.rejectedItems.map((item, idx) => (
              <li key={idx} className="flex justify-between items-center text-xs sm:text-sm">
                <span className="font-medium text-amber-950">
                  {item.product_name || `Product #${item.product_id}`}
                  {item.variant_name ? ` (${item.variant_name})` : ''}
                  {item.unfulfilled_quantity ? ` × ${item.unfulfilled_quantity}` : ''}
                </span>
                <span className="text-amber-700 bg-amber-100/80 px-2.5 py-0.5 rounded-full text-xs">
                  {item.reason}
                </span>
              </li>
            ))}
          </ul>
          <div className="flex items-center gap-3">
            <button
              onClick={onRetry}
              className="px-4 py-1.5 bg-amber-600 hover:bg-amber-700 text-white text-xs sm:text-sm font-semibold rounded-xl shadow-sm transition"
            >
              Retry Remaining Items
            </button>
            <button
              onClick={onDiscard}
              className="px-4 py-1.5 bg-amber-100 hover:bg-amber-200 text-amber-900 text-xs sm:text-sm font-semibold rounded-xl transition"
            >
              Dismiss &amp; Discard Remainder
            </button>
          </div>
        </div>
        <button
          onClick={onDismiss}
          className="text-amber-500 hover:text-amber-700 text-lg leading-none p-1"
          aria-label="Dismiss notice"
        >
          &times;
        </button>
      </div>
    </div>
  );
}
