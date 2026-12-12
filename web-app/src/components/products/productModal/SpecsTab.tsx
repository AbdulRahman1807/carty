import { ListChecks, Plus, Trash2 } from "lucide-react";
import type { ProductField } from "../../../api/productFields";
import { MAX_SPECIFICATIONS, visibleSpecs, type DraftProduct, type ValidationErrors } from "../../../lib/productDraft";
import { specSections, specText } from "../../../lib/specFields";
import type { ProductAttribute } from "../../../types/product";
import { FieldError, Label, SectionHeading } from "./fields";
import { inputCls } from "./styles";

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  onAdd: () => void;
  onUpdate: (idx: number, field: "key" | "value", val: string, visIdx: number) => void;
  onDelete: (idx: number) => void;
  /** The fields of the product's category; undefined while they're being fetched. */
  fields: ProductField[] | undefined;
  failed: boolean;
  /** The specifications as the product has them saved. */
  saved: ProductAttribute[];
  onFieldValue: (field: ProductField, value: string) => void;
}

const subheading = "mb-3 text-xs font-bold uppercase tracking-widest text-slate-400";

/** The product form's specifications: the category's fields, then others ("Warranty: 1 year"). */
export default function SpecsTab({ draft, isEdit, errors, onAdd, onUpdate, onDelete, fields, failed, saved, onFieldValue }: Props) {
  const specs = visibleSpecs(draft);
  const rows = draft.product_attributes ?? [];
  const sections = fields && specSections(rows, fields, saved);
  // Without the fields yet, every row is shown as it is, and none is called unused.
  const other = sections ? specs.filter((spec) => sections.other.includes(spec._realIdx)) : specs.filter((spec) => !spec.product_field_id);
  // Errors are keyed by a row's place among the rows shown.
  const place = (index: number) => specs.findIndex((spec) => spec._realIdx === index);
  const errorOf = (index: number | null) => {
    if (index === null) return undefined;
    const at = place(index);
    return errors[`specs.${at}.value`] ?? errors[`specs.${at}.key`];
  };

  return (
    <div>
      <SectionHeading icon={<ListChecks className="h-4 w-4" />}>Specifications</SectionHeading>
      <p className="-mt-3 mb-5 text-xs text-slate-500">
        Shown on the product page as a table, e.g. Warranty: 1 year. Search and collection rules use them too. A specification named Brand is listed under the Brand filter in the shop.
      </p>

      {failed && <p className="mb-5 text-sm text-rose-600">Couldn't load this category's fields. Close the product and open it again.</p>}
      {!fields && !failed && <p className="mb-5 text-sm text-slate-400">Loading fields…</p>}

      {sections && sections.fields.length > 0 && (
        <fieldset className="mb-8">
          <legend className={subheading}>Fields for this category</legend>
          <div className="grid gap-4 sm:grid-cols-2">
            {sections.fields.map(({ field, index }) => {
              const value = index === null ? "" : adoptedValue(field, rows[index]);
              const label = field.unit ? `${field.label} (${field.unit})` : field.label;
              const error = errorOf(index);
              return (
                <div key={field.id} data-err={error ? true : undefined}>
                  <Label>{label}</Label>
                  {field.kind === "pick_list" ? (
                    <select aria-label={label} value={value} disabled={!isEdit} onChange={(e) => onFieldValue(field, e.target.value)} className={inputCls(!!error)}>
                      <option value="">Not set</option>
                      {field.choices.map((choice) => <option key={choice} value={choice}>{choice}</option>)}
                    </select>
                  ) : (
                    <input
                      type="text"
                      inputMode={field.kind === "number" ? "decimal" : undefined}
                      aria-label={label}
                      maxLength={250}
                      value={value}
                      disabled={!isEdit}
                      onChange={(e) => onFieldValue(field, e.target.value)}
                      className={inputCls(!!error)}
                    />
                  )}
                  <FieldError error={error} />
                </div>
              );
            })}
          </div>
        </fieldset>
      )}

      {sections && (sections.fields.length > 0 || sections.unused.length > 0) && <p className={subheading}>Other specs</p>}

      {other.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-xl border-2 border-dashed border-slate-200 py-8 text-center">
          <ListChecks className="mb-2 h-8 w-8 text-slate-200" />
          <p className="text-sm font-medium text-slate-400">No other specifications</p>
          {isEdit && <p className="mt-1 text-xs text-slate-300">Click below to add one</p>}
        </div>
      ) : (
        <div className="space-y-3">
          {other.map((spec, row) => {
            const visIdx = place(spec._realIdx);
            const hint = sections?.hints[spec._realIdx];
            return (
              <div key={spec.id ?? `new-${spec._realIdx}`}>
                <div className="grid grid-cols-[minmax(0,2fr)_minmax(0,3fr)_auto] items-start gap-3">
                  {(["key", "value"] as const).map((part) => {
                    const errKey = `specs.${visIdx}.${part}`;
                    return (
                      <div key={part} data-err={errors[errKey] ? true : undefined}>
                        {row === 0 && <Label>{part === "key" ? "Name" : "Value"}</Label>}
                        <input
                          type="text"
                          aria-label={`Specification ${row + 1} ${part === "key" ? "name" : "value"}`}
                          placeholder={part === "key" ? "e.g. Material" : "e.g. 100% cotton"}
                          maxLength={part === "key" ? 60 : 250}
                          value={spec[part]}
                          disabled={!isEdit}
                          onChange={(e) => onUpdate(spec._realIdx, part, e.target.value, visIdx)}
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
                      className={`p-3 text-rose-400 hover:text-rose-600 hover:bg-rose-50 rounded-lg transition-colors ${row === 0 ? "mt-5" : ""}`}
                      title="Remove specification"
                      aria-label={`Remove specification ${row + 1}`}
                    >
                      <Trash2 className="w-4 h-4" />
                    </button>
                  ) : <span />}
                </div>
                {hint && <p className="mt-1 text-xs text-amber-700">{hint}</p>}
              </div>
            );
          })}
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

      {sections && sections.unused.length > 0 && (
        <div className="mt-8">
          <p className={subheading}>Not used by this category</p>
          <ul className="space-y-2" aria-label="Not used by this category">
            {sections.unused.map((index) => (
              <li key={rows[index].id ?? `new-${index}`} className="flex items-center justify-between gap-3 rounded-lg bg-slate-50 px-3 py-2 text-sm text-slate-600">
                <span>{rows[index].key}: {specText(rows[index])}</span>
                {isEdit && (
                  <button type="button" onClick={() => onDelete(index)} aria-label={`Remove ${rows[index].key}`} className="p-1 text-rose-400 hover:text-rose-600">
                    <Trash2 className="w-4 h-4" />
                  </button>
                )}
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}

// A saved specification shown in a field reads in the choice's spelling.
const adoptedValue = (field: ProductField, row: ProductAttribute) =>
  field.kind === "pick_list" ? field.choices.find((choice) => choice.toLowerCase() === row.value.trim().toLowerCase()) ?? row.value : row.value;
