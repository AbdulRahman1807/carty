import type { ProductVariant } from '../../types/product';
import { activeVariants, listHeading, optionValues, variantAfterChoice, variantGrid } from '../../lib/productVariants';

interface VariantPickerProps {
  variants: ProductVariant[] | undefined;
  optionNames: string[] | undefined;
  selectedVariant: ProductVariant | null;
  onSelect: (variant: ProductVariant) => void;
}

/** The product page's choice of variant: a row for each option (colour, then size), or one list of sizes. */
export default function VariantPicker({ variants, optionNames, selectedVariant, onSelect }: VariantPickerProps) {
  const sizes = activeVariants(variants);
  // A product chosen by colour and size shows a row for each; otherwise the sizes are one list.
  const grid = variantGrid(variants, optionNames);
  const chosen = optionValues(selectedVariant?.name);

  return (
    <>
      {/* Variants: a row of choices for each option name, e.g. Colour then Size */}
      {grid && (
        <div className="mb-6 space-y-4">
          {([0, 1] as const).map((row) => (
            <div key={grid.names[row]} role="group" aria-label={grid.names[row]}>
              <p className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-3">
                {grid.names[row]}
                <span className="ml-2 normal-case tracking-normal font-semibold text-gray-700">{chosen[row]}</span>
              </p>
              <div className="flex gap-2 flex-wrap">
                {grid.rows[row].map((choice) => {
                  const isSelected = chosen[row]?.toLowerCase() === choice.toLowerCase();
                  // A colour is out when none of its sizes is in stock; a size, when the chosen colour
                  // doesn't come in it. A size the colour has but is sold out stays pickable (struck
                  // through), to ask to be emailed when it is back.
                  const unavailable = row === 0
                    ? variantAfterChoice(grid, 0, choice, selectedVariant) === null
                    : !grid.find(chosen[0] ?? '', choice);
                  const soldOut = row === 1 && !unavailable && (grid.find(chosen[0] ?? '', choice)?.stock ?? 0) === 0;
                  return (
                    <button
                      key={choice}
                      type="button"
                      aria-pressed={isSelected}
                      disabled={unavailable}
                      onClick={() => {
                        const next = variantAfterChoice(grid, row, choice, selectedVariant);
                        if (next) onSelect(next);
                      }}
                      className={`px-4 py-2 rounded-xl border text-sm font-semibold transition-all ${isSelected
                        ? 'border-indigo-500 bg-indigo-50 text-indigo-700 shadow-xs'
                        : unavailable
                          ? 'border-gray-200 text-gray-300 line-through cursor-not-allowed'
                          : soldOut
                            ? 'border-gray-200 text-gray-400 line-through hover:border-gray-300'
                          : 'border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                        }`}
                    >
                      {choice}
                    </button>
                  );
                })}
              </div>
            </div>
          ))}
        </div>
      )}

      {!grid && sizes.length > 0 && (
        <div className="mb-6">
          <p className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-3">{listHeading(optionNames)}</p>
          <div className="flex gap-2 flex-wrap">
            {sizes.map((variant) => {
              const isSelected = selectedVariant?.id === variant.id;
              const isOOS = variant.stock === 0;
              return (
                <button
                  key={variant.id}
                  onClick={() => onSelect(variant)}
                  className={`px-4 py-2 rounded-xl border text-sm font-semibold transition-all ${isSelected
                    ? 'border-indigo-500 bg-indigo-50 text-indigo-700 shadow-xs'
                    : isOOS
                      // Still pickable: a sold-out size offers "Email me when it's back".
                      ? 'border-gray-200 text-gray-400 hover:border-gray-300'
                      : 'border-gray-200 text-gray-700 hover:border-indigo-300 hover:text-indigo-600'
                    }`}
                >
                  {variant.name}
                  {isOOS && <span className="ml-1 text-xs">(OOS)</span>}
                </button>
              );
            })}
          </div>
        </div>
      )}
    </>
  );
}
