import { formatMoney, type Money } from '../../lib/money';
import { mrpDiscount } from '../../lib/productVariants';
import { useStorefront } from '../../contexts/useStorefront';

interface MrpPriceProps {
  price: Money;
  mrp: Money | null | undefined;
  className?: string;
}

/**
 * "M.R.P.: ~~₹799~~ 38% off" beside a price. Shown only when the store's prices include GST: the
 * MRP is inclusive of all taxes, so comparing it with a price before GST would overstate the discount.
 */
export default function MrpPrice({ price, mrp, className = '' }: MrpPriceProps) {
  const { config } = useStorefront();
  const discount = mrpDiscount(price, mrp);
  if (!discount || config?.policies?.prices_include_tax === false) return null;

  return (
    <span className={`inline-flex items-baseline gap-x-1.5 whitespace-nowrap ${className}`}>
      <span className="text-gray-500">
        M.R.P.: <s>{formatMoney(discount.mrp)}</s>
      </span>
      {discount.percentOff > 0 && <span className="font-bold text-emerald-600">{discount.percentOff}% off</span>}
    </span>
  );
}
