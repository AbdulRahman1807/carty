import { Hash, Package, Plus, Trash2 } from "lucide-react";
import type { Variant } from "../productForm";
import { optionPreview, visibleVariants, type DraftProduct, type ValidationErrors } from "../../../lib/productDraft";
import { OPTION_SEPARATOR } from "../../../lib/productVariants";
import { FieldError, Label, SectionHeading } from "./fields";
import { inputCls } from "./styles";

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  set: <K extends keyof DraftProduct>(key: K, val: DraftProduct[K]) => void;
  onAdd: () => void;
  onUpdate: <K extends keyof Variant>(idx: number, key: K, val: Variant[K]) => void;
  onDelete: (idx: number) => void;
}

/** The product form's option names and variants. */
export default function VariantsTab({ draft, isEdit, errors, set, onAdd, onUpdate, onDelete }: Props) {
  const variants = visibleVariants(draft);
  const preview = optionPreview(draft);

  return (
    <div>
      <SectionHeading icon={<Package className="h-4 w-4" />}>Variants</SectionHeading>

      {/* What the variants are chosen by: shoppers then pick a size and a finish, not one long list. */}
      <div className="mb-5 rounded-2xl border border-slate-100 bg-white p-5 shadow-xs">
        <Label>Options (optional)</Label>
        <p className="mb-3 text-xs text-slate-500">
          For a product chosen by two things, like size and finish, name them here and name each variant like Large{OPTION_SEPARATOR}Matte.
          Shoppers then pick a size, then a finish.
        </p>
        <div className="grid grid-cols-2 gap-4" data-err={errors.option_names ? true : undefined}>
          {([0, 1] as const).map((slot) => (
            <input
              key={slot}
              type="text"
              aria-label={slot === 0 ? "First option name" : "Second option name"}
              placeholder={slot === 0 ? "e.g. Size" : "e.g. Finish"}
              maxLength={30}
              value={draft.option_names?.[slot] ?? ""}
              disabled={!isEdit}
              onChange={(e) => {
                const names = [draft.option_names?.[0] ?? "", draft.option_names?.[1] ?? ""];
                names[slot] = e.target.value;
                set("option_names", names);
              }}
              className={inputCls(!!errors.option_names)}
            />
          ))}
        </div>
        <FieldError error={errors.option_names} />
        {preview && <p className="mt-3 text-xs text-slate-500">{preview}</p>}
      </div>

      {variants.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-xl border-2 border-dashed border-slate-200 py-12 text-center">
          <Package className="mb-2 h-8 w-8 text-slate-200" />
          <p className="text-sm font-medium text-slate-400">No variants yet</p>
          {isEdit && <p className="mt-1 text-xs text-slate-300">Click below to add one</p>}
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
              <div className="grid grid-cols-2 sm:grid-cols-5 gap-4">
                {(["name", "price", "mrp", "stock", "sku"] as const).map((field) => {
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

      {isEdit && (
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
