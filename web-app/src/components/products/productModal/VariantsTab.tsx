import { Hash, Package, Plus, Trash2 } from "lucide-react";
import type { Variant } from "../productForm";
import { visibleVariants, type DraftProduct, type ValidationErrors } from "../../../lib/productDraft";
import { addCombination, asksForName, missingCombinations, optionCount } from "../../../lib/variantOptions";
import { FieldError, Label, SectionHeading } from "./fields";
import OptionsEditor, { type OptionsChange } from "./OptionsEditor";
import { inputCls } from "./styles";

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  onChange: (change: OptionsChange) => void;
  onAdd: () => void;
  onUpdate: <K extends keyof Variant>(idx: number, key: K, val: Variant[K]) => void;
  onDelete: (idx: number) => void;
}

/** The product form's options and variants. */
export default function VariantsTab({ draft, isEdit, errors, onChange, onAdd, onUpdate, onDelete }: Props) {
  const variants = visibleVariants(draft);
  const names = draft.option_names ?? [];
  // With no options and no variants there is nothing to make one from but this button.
  const bare = variants.length === 0 && optionCount(names) === 0;
  const unsold = missingCombinations(draft.variants ?? [], names);

  return (
    <div>
      <SectionHeading icon={<Package className="h-4 w-4" />}>Variants</SectionHeading>

      <OptionsEditor draft={draft} isEdit={isEdit} errors={errors} onChange={onChange} />

      {variants.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-xl border-2 border-dashed border-slate-200 py-12 text-center">
          <Package className="mb-2 h-8 w-8 text-slate-200" />
          <p className="text-sm font-medium text-slate-400">No variants yet</p>
          {isEdit && <p className="mt-1 text-xs text-slate-300">{bare ? "Click below to add one" : "Add option values above"}</p>}
          {errors.variants && (
            <div data-err className="mt-2">
              <FieldError error={errors.variants} />
            </div>
          )}
        </div>
      ) : (
        <div className="space-y-3">
          {variants.map((v, visIdx) => (
            <div
              key={v.id ?? v._realIdx}
              className="bg-white rounded-2xl p-5 border border-slate-100 shadow-xs relative group hover:border-primary-200 transition-colors duration-300"
            >
              <div className="absolute -left-2.5 top-5 w-1 h-8 bg-linear-to-b from-primary-400 to-secondary-400 rounded-r-md opacity-0 group-hover:opacity-100 transition-opacity" />
              <div className="flex justify-between items-start mb-4">
                <div className="flex items-center gap-2">
                  <span className="flex h-6 w-6 items-center justify-center rounded-md bg-slate-100 text-slate-500">
                    <Hash className="h-3.5 w-3.5" />
                  </span>
                  <p className="text-sm font-semibold text-slate-700">
                    Variant {visIdx + 1}
                    {v.name && <span className="ml-1 font-normal text-slate-400">— {v.name}</span>}
                  </p>
                  {!asksForName(v, names, variants.length) && <FieldError error={errors[`variants.${visIdx}.name`]} />}
                </div>
                {isEdit && (
                  <button
                    type="button"
                    onClick={() => onDelete(v._realIdx)}
                    className="p-2 text-rose-400 hover:text-rose-600 hover:bg-rose-50 rounded-lg transition-colors absolute top-3 right-3 opacity-0 group-hover:opacity-100 focus:opacity-100"
                    title="Remove variant"
                  >
                    <Trash2 className="w-4 h-4" />
                  </button>
                )}
              </div>

              {/* Variant fields */}
              <div className={`grid grid-cols-2 gap-4 ${asksForName(v, names, variants.length) ? "sm:grid-cols-5" : "sm:grid-cols-4"}`}>
                {(["name", "price", "mrp", "stock", "sku"] as const).filter((field) => field !== "name" || asksForName(v, names, variants.length)).map((field) => {
                  const errKey = `variants.${visIdx}.${field}`;
                  return (
                    <div key={field}>
                      <Label>{field === "mrp" ? "MRP (optional)" : field}</Label>
                      <input
                        type={field === "price" || field === "mrp" || field === "stock" ? "number" : "text"}
                        placeholder={field === "price" ? "0.00" : field === "mrp" ? "Printed MRP" : field === "stock" ? "0" : field === "sku" ? "SKU-001" : "e.g. Large"}
                        value={v[field] ?? ""}
                        disabled={!isEdit}
                        onChange={(e) =>
                          onUpdate(
                            v._realIdx,
                            field,
                            field === "stock"
                              ? e.target.value === "" ? "" : Number(e.target.value)
                              : e.target.value
                          )
                        }
                        className={inputCls(!!errors[errKey])}
                      />
                      <FieldError error={errors[errKey]} />
                    </div>
                  );
                })}
              </div>
            </div>
          ))}
        </div>
      )}

      {isEdit && unsold.length > 0 && (
        <div className="mt-4 flex flex-wrap items-center gap-2 text-xs text-slate-500">
          <span>Not sold:</span>
          {unsold.map((name) => (
            <button key={name} type="button" aria-label={`Sell ${name}`} onClick={() => onChange({ variants: addCombination(draft.variants ?? [], name), option_names: names })}
              className="flex items-center gap-1 rounded-full border border-slate-200 px-3 py-1 font-semibold text-slate-600 hover:bg-slate-100">
              <Plus className="h-3 w-3" /> {name}
            </button>
          ))}
        </div>
      )}

      {isEdit && bare && (
        <button
          onClick={onAdd}
          className="mt-4 flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-semibold text-slate-500 transition hover:bg-slate-100 hover:text-slate-800"
        >
          <Plus className="h-4 w-4" /> Add variant
        </button>
      )}
    </div>
  );
}
