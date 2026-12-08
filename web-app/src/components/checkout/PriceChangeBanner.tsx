import { CheckCircle2, Sparkles } from 'lucide-react';
import type { PriceChangeNotice } from '../../lib/checkout';
import { formatPaise } from '../../lib/money';

/** Item prices changed since the cart was priced: asks the customer to accept the new total, then confirms they did. */
export default function PriceChangeBanner({ notice, subtotalShownPaise, discountPaise, onAccept }: {
  notice: PriceChangeNotice;
  subtotalShownPaise: number;
  discountPaise: number;
  onAccept: () => void;
}) {
  return (
    <>
      {!notice.acknowledged && (notice.newTotalPaise > 0 || subtotalShownPaise === 0 || discountPaise >= subtotalShownPaise) && (
        <div className="bg-amber-50 border-2 border-amber-300 rounded-2xl p-5 shadow-sm text-amber-950">
          <div className="flex items-start gap-3.5">
            <div className="w-9 h-9 rounded-xl bg-amber-200 text-amber-800 flex items-center justify-center flex-shrink-0 mt-0.5">
              <Sparkles className="w-5 h-5" />
            </div>
            <div className="flex-1">
              <h4 className="font-bold text-sm text-amber-950">Notice: Item Pricing Has Changed</h4>
              <p className="text-xs text-amber-900 mt-1 leading-relaxed">
                The catalog price for one or more items changed after being added to your cart. 
                Your previous estimated total was <strong>{formatPaise(notice.oldTotalPaise)}</strong>. 
                The authoritative store total is now <strong>{formatPaise(notice.newTotalPaise)}</strong>.
              </p>
              <button
                type="button"
                onClick={onAccept}
                className="mt-3.5 px-4 py-2 bg-amber-600 hover:bg-amber-700 text-white font-bold text-xs rounded-xl shadow-sm transition-all"
              >
                I understand and accept the updated total of {formatPaise(notice.newTotalPaise)}
              </button>
            </div>
          </div>
        </div>
      )}

      {notice.acknowledged && (
        <div className="p-3.5 bg-emerald-50 border border-emerald-200 rounded-xl text-emerald-800 text-xs flex items-center gap-2.5">
          <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
          <span>Updated total of <strong>{formatPaise(notice.newTotalPaise)}</strong> has been reviewed and accepted.</span>
        </div>
      )}
    </>
  );
}
