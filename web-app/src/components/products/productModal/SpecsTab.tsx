import { ListChecks, Plus, Trash2 } from "lucide-react";
import { MAX_SPECIFICATIONS, visibleSpecs, type DraftProduct, type ValidationErrors } from "../../../lib/productDraft";
import { FieldError, Label, SectionHeading } from "./fields";
import { inputCls } from "./styles";

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  onAdd: () => void;
  onUpdate: (idx: number, field: "key" | "value", val: string, visIdx: number) => void;
  onDelete: (idx: number) => void;
}

/** The product form's specifications ("Material: Cotton"). */
export default function SpecsTab({ draft, isEdit, errors, onAdd, onUpdate, onDelete }: Props) {
  const specs = visibleSpecs(draft);

  return (
    <div>
      <SectionHeading icon={<ListChecks className="h-4 w-4" />}>Specifications</SectionHeading>
      <p className="-mt-3 mb-5 text-xs text-slate-500">
        Shown on the product page as a table, e.g. Material: Cotton. Search and collection rules use them too. A specification named Brand is listed under the Brand filter in the shop.
      </p>

      {specs.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-xl border-2 border-dashed border-slate-200 py-12 text-center">
          <ListChecks className="mb-2 h-8 w-8 text-slate-200" />
          <p className="text-sm font-medium text-slate-400">No specifications yet</p>
          {isEdit && <p className="mt-1 text-xs text-slate-300">Click below to add one</p>}
        </div>
      ) : (
        <div className="space-y-3">
          {specs.map((spec, visIdx) => (
            <div key={spec.id ?? `new-${spec._realIdx}`} className="grid grid-cols-[minmax(0,2fr)_minmax(0,3fr)_auto] items-start gap-3">
              {(["key", "value"] as const).map((field) => {
                const errKey = `specs.${visIdx}.${field}`;
                return (
                  <div key={field} data-err={errors[errKey] ? true : undefined}>
                    {visIdx === 0 && <Label>{field === "key" ? "Name" : "Value"}</Label>}
                    <input
                      type="text"
                      aria-label={`Specification ${visIdx + 1} ${field === "key" ? "name" : "value"}`}
                      placeholder={field === "key" ? "e.g. Material" : "e.g. 100% cotton"}
                      maxLength={field === "key" ? 60 : 250}
                      value={spec[field]}
                      disabled={!isEdit}
                      onChange={(e) => onUpdate(spec._realIdx, field, e.target.value, visIdx)}
                      className={inputCls(!!errors[errKey])}
                    />
                    <FieldError error={errors[errKey]} />
                  </div>
                );
              })}
              {isEdit ? (
                <button
                  type="button"
                  onClick={() => onDelete(spec._realIdx)}
                  className={`p-3 text-rose-400 hover:text-rose-600 hover:bg-rose-50 rounded-lg transition-colors ${visIdx === 0 ? "mt-5" : ""}`}
                  title="Remove specification"
                  aria-label={`Remove specification ${visIdx + 1}`}
                >
                  <Trash2 className="w-4 h-4" />
                </button>
              ) : <span />}
            </div>
          ))}
        </div>
      )}

      {errors.specs && <FieldError error={errors.specs} />}

      {isEdit && specs.length < MAX_SPECIFICATIONS && (
        <button
          onClick={onAdd}
          className="mt-4 flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-semibold text-slate-500 transition hover:bg-slate-100 hover:text-slate-800"
        >
          <Plus className="h-4 w-4" /> Add specification
        </button>
      )}
    </div>
  );
}
