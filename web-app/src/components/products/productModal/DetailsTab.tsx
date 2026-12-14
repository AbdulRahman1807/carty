import { Eye, Package, Pencil, Tag } from "lucide-react";
import { SafeHtml } from "../../common/SafeHtml";
import { GST_RATES } from "../../../lib/storeSettings";
import type { DraftProduct, ValidationErrors } from "../../../lib/productDraft";
import { FieldError, Label, SectionHeading } from "./fields";
import { STATUS_CONFIG, inputCls, selectCls } from "./styles";

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  set: <K extends keyof DraftProduct>(key: K, val: DraftProduct[K]) => void;
  categories: { id: number; name: string }[];
}

/** The product form's name, description, status, category and tax details. */
export default function DetailsTab({ draft, isEdit, errors, set, categories }: Props) {
  const statusCfg = STATUS_CONFIG[draft.status] ?? STATUS_CONFIG.inactive;
  const gstLabel = GST_RATES.find(([rate]) => String(rate) === draft.gst_rate)?.[1];

  return (
    <div className="space-y-7">

      <section>
        <SectionHeading icon={<Package className="h-4 w-4" />}>Product Name</SectionHeading>
        {isEdit ? (
          <div data-err={errors.name ? true : undefined}>
            <input
              type="text"
              placeholder="Product name..."
              value={draft.name}
              onChange={(e) => {
                set("name", e.target.value);
                set("slug", e.target.value.toLowerCase().trim().replace(/\s+/g, "-").replace(/[^a-z0-9-]/g, ""));
              }}
              className={inputCls(!!errors.name)}
            />
            <FieldError error={errors.name} />
          </div>
        ) : (
          <p className="text-sm font-semibold text-slate-800">{draft.name}</p>
        )}
      </section>

      <section>
        <SectionHeading icon={<Pencil className="h-4 w-4" />}>Description</SectionHeading>
        {isEdit ? (
          <>
            <textarea
              rows={4}
              value={draft.description ?? ""}
              onChange={(e) => set("description", e.target.value)}
              placeholder="Write a compelling product description…"
              className={`w-full resize-none rounded-xl border px-4 py-3 text-sm leading-relaxed outline-hidden transition placeholder:text-slate-300 focus:ring-2 ${errors.description
                ? "border-red-300 bg-red-50/40 text-red-700 focus:ring-red-100"
                : "border-slate-200 bg-white text-slate-700 focus:border-slate-400 focus:ring-slate-100"
                }`}
            />
            <FieldError error={errors.description} />
          </>
        ) : draft.description ? (
          <SafeHtml html={draft.description} className="prose prose-sm text-slate-600 max-w-none" />
        ) : (
          <p className="text-sm leading-relaxed text-slate-600">
            <span className="italic text-slate-300">No description.</span>
          </p>
        )}
      </section>

      <section>
        <SectionHeading icon={<Eye className="h-4 w-4" />}>General</SectionHeading>
        <div className="grid grid-cols-2 gap-4">

          {/* Status */}
          <div>
            <Label>
              <span className="flex items-center gap-1"><Eye className="h-3 w-3" /> Status</span>
            </Label>
            {isEdit ? (
              <div data-err={errors.status ? true : undefined}>
                <select
                  value={draft.status}
                  onChange={(e) => set("status", e.target.value)}
                  className={selectCls(!!errors.status)}
                >
                  <option value="active">Active</option>
                  <option value="inactive">Inactive</option>
                  <option value="draft">Draft</option>
                </select>
                <FieldError error={errors.status} />
              </div>
            ) : (
              <span className={`mt-1 inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-xs font-semibold capitalize ${statusCfg.pill}`}>
                <span className="h-1.5 w-1.5 rounded-full" style={{ backgroundColor: statusCfg.dot }} />
                {statusCfg.label}
              </span>
            )}
          </div>

          {/* Category */}
          <div>
            <Label>
              <span className="flex items-center gap-1"><Tag className="h-3 w-3" /> Category</span>
            </Label>
            {isEdit ? (
              <div data-err={errors.category_id ? true : undefined}>
                <select
                  value={(draft.category_id ?? draft.category?.id) || ""}
                  // 0 is "no category", which a draft may be saved with.
                  onChange={(e) => set("category_id", Number(e.target.value))}
                  className={selectCls(!!errors.category_id)}
                >
                  <option value="">Select category…</option>
                  {categories.map((c) => (
                    <option key={c.id} value={c.id}>{c.name}</option>
                  ))}
                </select>
                <FieldError error={errors.category_id} />
              </div>
            ) : (
              <p className="mt-1 text-sm font-medium text-slate-800">
                {draft.category?.name ?? <span className="text-slate-300 italic">Uncategorised</span>}
              </p>
            )}
          </div>

          {/* Tax */}
          <div>
            <Label>GST rate</Label>
            {isEdit ? (
              <select
                aria-label="GST rate"
                value={draft.gst_rate ?? ""}
                onChange={(e) => set("gst_rate", e.target.value)}
                className={selectCls(false)}
              >
                <option value="">Store default</option>
                {GST_RATES.map(([rate, label]) => (
                  <option key={rate} value={String(rate)}>{label}</option>
                ))}
              </select>
            ) : (
              <p className="mt-1 text-sm font-medium text-slate-800">{gstLabel ?? "Store default"}</p>
            )}
          </div>
          <div>
            <Label>HSN code</Label>
            {isEdit ? (
              <div data-err={errors.hsn_code ? true : undefined}>
                <input
                  type="text"
                  inputMode="numeric"
                  maxLength={8}
                  aria-label="HSN code"
                  value={draft.hsn_code ?? ""}
                  onChange={(e) => set("hsn_code", e.target.value)}
                  className={inputCls(!!errors.hsn_code)}
                />
                <FieldError error={errors.hsn_code} />
              </div>
            ) : (
              <p className="mt-1 text-sm font-medium text-slate-800">{draft.hsn_code || "—"}</p>
            )}
          </div>
        </div>
      </section>

    </div>
  );
}
