import { useState, useRef, useEffect } from "react";
import { createPortal } from "react-dom";
import { X, Pencil, Check, AlertCircle, Package, Loader2 } from "lucide-react";
import type { ImageItem, ProductFormValues, Variant } from "./productForm";
import type { ProductPayload } from "../../services/productService";
import {
  draftFromProduct, draftToSave, productPayload, validateDraft, visibleSpecs,
  type DraftProduct, type ProductTab, type ValidationErrors,
} from "../../lib/productDraft";
import ImagePanel from "./productModal/ImagePanel";
import DetailsTab from "./productModal/DetailsTab";
import VariantsTab from "./productModal/VariantsTab";
import type { OptionsChange } from "./productModal/OptionsEditor";
import SpecsTab from "./productModal/SpecsTab";
import { useApplicableFields } from "../../hooks/useProductFields";
import { adoptSpecs } from "../../lib/specFields";
import { useSpecRows } from "./productModal/useSpecRows";

interface Props {
  product: ProductFormValues | null;
  isOpen: boolean;
  onClose: () => void;
  /** Saves the product; resolves true once saved (the form then closes), false if it wasn't. */
  onSave?: (payload: ProductPayload) => Promise<boolean>;
  categories?: { id: number; name: string }[];
  initialMode?: "view" | "edit";
}

/*
 * The admin's product form: view a product, or edit it and save. The rules (validation, what is
 * sent) are in lib/productDraft; the photos and each tab are components in ./productModal.
 */
export default function ProductModal({
  product,
  isOpen,
  onClose,
  onSave,
  categories = [],
  initialMode = "view",
}: Props) {
  const [mode, setMode] = useState<"view" | "edit">(initialMode);
  const [draft, setDraft] = useState<DraftProduct | null>(() => (product ? draftFromProduct(product) : null));
  const [activeImg, setActiveImg] = useState(0);
  const [deletedImageIds, setDeletedImageIds] = useState<number[]>([]);
  const [errors, setErrors] = useState<ValidationErrors>({});
  const [tab, setTab] = useState<ProductTab>("details");
  // A save is on its way to the server: the form stays open and locked until it answers.
  const [saving, setSaving] = useState(false);
  const contentRef = useRef<HTMLDivElement>(null);
  const previewsRef = useRef<string[]>([]);

  // Previews of new photos are freed once the form no longer shows them.
  useEffect(() => {
    const shownUrls = (draft?.images ?? []).flatMap((image) => (image.file ? [image.url] : []));
    previewsRef.current.filter((url) => !shownUrls.includes(url)).forEach((url) => URL.revokeObjectURL(url));
    previewsRef.current = shownUrls;
  }, [draft]);
  useEffect(() => () => previewsRef.current.forEach((url) => URL.revokeObjectURL(url)), []);


  const isEdit = mode === "edit";

  // The fields a product in the chosen category has.
  const categoryId = Number(draft?.category_id ?? draft?.category?.id) || null;
  const applicable = useApplicableFields(categoryId, isOpen && Boolean(draft));
  const fields = applicable.data ?? [];
  const savedSpecs = product?.product_attributes ?? [];
  const clearErr = (field: string) =>
    setErrors((p) => { if (!p[field]) return p; const n = { ...p }; delete n[field]; return n; });
  const { addSpec, updateSpec, deleteSpec, changeFieldValue } = useSpecRows({ setDraft, setErrors, clearErr, fields, savedSpecs });

  // The form as `product` has it: unsaved changes, new photos and problems dropped.
  const startOver = () => {
    setMode(initialMode);
    setDraft(product ? draftFromProduct(product) : null);
    setDeletedImageIds([]);
    setActiveImg(0);
    setErrors({});
  };

  /* ── Sync: another product (or mode) given, the form starts over from it ── */
  const [shown, setShown] = useState({ product, initialMode });
  if (shown.product !== product || shown.initialMode !== initialMode) {
    setShown({ product, initialMode });
    if (product) {
      startOver();
      setTab("details");
    }
  }

  const handleClose = () => {
    if (saving) return;
    startOver();
    onClose();
  };

  /* ── ESC ── */
  useEffect(() => {
    const h = (e: KeyboardEvent) => { if (e.key === "Escape") handleClose(); };
    if (isOpen) window.addEventListener("keydown", h);
    return () => window.removeEventListener("keydown", h);
  }, [isOpen, saving]); // eslint-disable-line -- re-bound when saving changes, so Escape can't close mid-save

  useEffect(() => {
    if (!isOpen) return;

    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";

    return () => {
      document.body.style.overflow = previousOverflow;
    };
  }, [isOpen]);

  if (!isOpen || !product || !draft) return null;

  /* ── Validation ── */
  const validate = (target: DraftProduct = draft) => {
    const { errors: errs, firstTab } = validateDraft(target, fields);
    if (Object.keys(errs).length === 0) { setErrors({}); return true; }
    // Show the tab the first problem is on.
    setTab(firstTab);
    setErrors(errs);
    setTimeout(() => {
      contentRef.current?.querySelector("[data-err]")?.scrollIntoView({ behavior: "smooth", block: "center" });
    }, 50);
    return false;
  };

  /* ── Handlers ── */

  const set = <K extends keyof DraftProduct,>(key: K, val: DraftProduct[K]) => {
    setDraft((p) => (p ? { ...p, [key]: val } : p));
    clearErr(key as string);
  };

  /** Saves the form; `status` overrides the chosen status ("Save as draft"). */
  const handleSave = async (status?: string) => {
    if (!draft || saving) return;
    const toSave = draftToSave(draft, status);
    setDraft(toSave);
    if (!validate(toSave)) return;
    // Saved specifications that are shown in a field are linked to it.
    const linked = { ...toSave, product_attributes: adoptSpecs(toSave.product_attributes ?? [], fields, savedSpecs) };
    const newFiles = linked.images.flatMap((image) => (image.file ? [image.file] : []));
    const payload = productPayload(linked, newFiles, deletedImageIds);
    if (!onSave) return;
    // Stay in the form until the server has accepted the product: if it refuses (the reason
    // is shown as a toast), everything typed is still here to fix.
    setSaving(true);
    let saved = false;
    try {
      saved = await onSave(payload);
    } finally {
      setSaving(false);
    }
    if (saved) closeAfterSave();
  };

  // Like handleClose, which a save in progress would block.
  const closeAfterSave = () => {
    setMode(initialMode);
    setDraft(product ? draftFromProduct(product) : null);
    setDeletedImageIds([]);
    setActiveImg(0);
    setErrors({});
    onClose();
  };

  // Discard: a new product's form closes; an existing product goes back to how it was saved.
  const discardChanges = () => {
    if (!product?.id) {
      handleClose();
      return;
    }
    setDraft(draftFromProduct(product));
    setDeletedImageIds([]);
    setErrors({});
    setMode("view");
  };

  /* ── Variants ── */
  // Options and the variants they make change together; problems keyed by row no longer line up.
  const changeOptions = (change: OptionsChange) => {
    setDraft((p) => (p ? { ...p, ...change } : p));
    setErrors((p) => Object.fromEntries(Object.entries(p).filter(([key]) => !/^(variants|option_names)/.test(key))));
  };

  const addVariant = () =>
    setDraft((p) => p ? { ...p, variants: [...(p.variants ?? []), { price: "", mrp: "", sku: "", stock: "" }] } : p);

  const updateVariant = <K extends keyof Variant>(idx: number, key: K, val: Variant[K]) => {
    setDraft((p) =>
      p ? { ...p, variants: p.variants?.map((v, i) => i === idx ? { ...v, [key]: val } : v) } : p
    );
    clearErr(`variants.${idx}.${key}`);
  };

  const deleteVariant = (idx: number) =>
    setDraft((p) => {
      if (!p?.variants) return p;
      const v = p.variants[idx];
      if (v.id) return { ...p, variants: p.variants.map((x, i) => i === idx ? { ...x, _destroy: true } : x) };
      return { ...p, variants: p.variants.filter((_, i) => i !== idx) };
    });

  /* ── Images ── */
  const addImages = (files: FileList | null) => {
    if (!files) return;
    const arr = Array.from(files).filter((f) => f.type.startsWith("image/"));
    const items: ImageItem[] = arr.map((file) => ({ url: URL.createObjectURL(file), file }));
    setDraft((p) => p ? { ...p, images: [...p.images, ...items] } : p);
  };

  const deleteImage = (i: number) => {
    const img = draft.images[i];
    if (img?.id) setDeletedImageIds((p) => img.id && !p.includes(img.id) ? [...p, img.id] : p);
    const imgs = draft.images.filter((_, idx) => idx !== i);
    setDraft((p) => p ? { ...p, images: imgs } : p);
    setActiveImg(Math.max(0, Math.min(activeImg, imgs.length - 1)));
  };

  const handleImageUpload = (e: React.ChangeEvent<HTMLInputElement>) => {
    addImages(e.target.files);
    e.target.value = ""; // Clear the input so the same file can be selected again
  };

  /* ── Derived ── */
  const hasErrors = Object.keys(errors).length > 0;

  return createPortal(
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 sm:p-6 pb-20 sm:pb-6">
      <div
        className="absolute inset-0 bg-slate-900/40 backdrop-blur-md transition-opacity animate-in fade-in duration-300"
        onClick={handleClose}
      />
      
      <div className="relative flex flex-col w-full max-w-6xl h-[95vh] sm:h-[90vh] bg-white sm:rounded-3xl shadow-[0_20px_60px_-15px_rgba(0,0,0,0.3)] overflow-hidden animate-in zoom-in-95 duration-300 ring-1 ring-slate-900/5">
        
        {/* Top Header */}
        <div className="shrink-0 bg-white border-b border-slate-100/80 px-4 sm:px-8 py-4 flex items-center gap-4 sm:gap-6 sticky top-0 z-10">
          
          <div className="flex items-center gap-4 flex-1 min-w-0 group cursor-pointer">
            <div className="w-12 h-12 bg-linear-to-br from-primary-500 to-secondary-500 rounded-2xl flex items-center justify-center shrink-0 shadow-lg shadow-primary-500/20 group-hover:shadow-primary-500/40 group-hover:scale-105 transition-all duration-300 ring-4 ring-primary-50">
              <Package className="w-6 h-6 text-white" />
            </div>
            <div className="flex-1 min-w-0">
              <p className="text-[11px] font-bold text-primary-600 tracking-wider mb-0.5 uppercase">
                {!product?.id ? "New Product" : isEdit ? "Edit Product" : "Product"}
              </p>
              <h2 className="text-xl sm:text-2xl font-display font-bold text-slate-900 truncate">
                {draft.name || "Untitled Product"}
              </h2>
            </div>
          </div>

          <div className="flex items-center gap-3">
            {isEdit && hasErrors && (
              <span className="flex items-center gap-1.5 rounded-full border border-rose-200 bg-rose-50 px-3 py-1 text-xs font-medium text-rose-600">
                <AlertCircle className="h-3 w-3" /> Fix errors
              </span>
            )}
            {isEdit ? (
              <>
                <button
                  onClick={discardChanges}
                  disabled={saving}
                  className="disabled:cursor-not-allowed disabled:opacity-50 px-4 py-2 text-sm font-semibold text-slate-600 hover:text-slate-900 bg-white hover:bg-slate-50 border border-slate-200 hover:border-slate-300 rounded-xl transition-all shadow-xs flex items-center gap-2"
                >
                  <X className="w-4 h-4" />
                  Discard
                </button>
                {!draft.id && (
                  <button
                    onClick={() => handleSave("draft")}
                    disabled={saving}
                    className="disabled:cursor-not-allowed disabled:opacity-50 px-4 py-2 text-sm font-semibold text-slate-600 hover:text-slate-900 bg-white hover:bg-slate-50 border border-slate-200 hover:border-slate-300 rounded-xl transition-all shadow-xs flex items-center gap-2"
                  >
                    Save as draft
                  </button>
                )}
                <button
                  onClick={() => handleSave()}
                  disabled={saving}
                  aria-busy={saving}
                  className="disabled:cursor-wait disabled:opacity-70 disabled:hover:translate-y-0 px-5 py-2 text-sm font-semibold text-white bg-linear-to-r from-primary-600 to-indigo-600 hover:from-primary-700 hover:to-indigo-700 rounded-xl transition-all shadow-md shadow-primary-500/20 hover:shadow-lg hover:shadow-primary-500/40 hover:-translate-y-0.5 flex items-center gap-2 active:scale-95"
                >
                  {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Check className="w-4 h-4" />}
                  {saving ? "Saving…" : "Save changes"}
                </button>
              </>
            ) : (
              <button
                onClick={() => setMode("edit")}
                className="px-4 py-2 text-sm font-semibold text-slate-600 hover:text-slate-900 bg-white hover:bg-slate-50 border border-slate-200 hover:border-slate-300 rounded-xl transition-all shadow-xs flex items-center gap-2"
              >
                <Pencil className="w-4 h-4" /> Edit
              </button>
            )}
            <button
              onClick={handleClose}
              disabled={saving}
              aria-label="Close"
              className="disabled:cursor-not-allowed disabled:opacity-50 ml-1 flex h-9 w-9 items-center justify-center rounded-xl text-slate-400 transition hover:bg-slate-100 hover:text-slate-700"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        {/* ══ TAB ROW ══ */}
        <div className="flex gap-6 px-4 sm:px-8 bg-slate-50/50 border-b border-slate-100/80">
            {[
              { id: "details", label: "Details" },
              { id: "variants", label: "Variants", count: draft.variants?.filter((v) => !v._destroy).length || 0 },
              { id: "specs", label: "Specifications", count: visibleSpecs(draft).length },
            ].map((t) => (
              <button
                key={t.id}
                onClick={() => setTab(t.id as ProductTab)}
                className={`relative py-4 text-sm font-medium transition-colors outline-hidden focus-visible:ring-2 focus-visible:ring-primary-500/50 rounded-sm ${
                  tab === t.id
                    ? "text-primary-700 font-semibold"
                    : "text-slate-500 hover:text-slate-800"
                }`}
              >
                <div className="flex items-center gap-2">
                  {t.label}
                  {t.count !== undefined && (
                    <span
                      className={`px-2 py-0.5 rounded-full text-xs transition-colors ${
                        tab === t.id ? "bg-primary-100 text-primary-700" : "bg-slate-200 text-slate-600"
                      }`}
                    >
                      {t.count}
                    </span>
                  )}
                </div>
                {tab === t.id && (
                  <div className="absolute bottom-0 left-0 right-0 h-0.5 bg-primary-500 rounded-t-full shadow-[0_-2px_8px_rgba(99,102,241,0.5)]" />
                )}
              </button>
            ))}
          </div>

        {/* ══ BODY ══ */}
        <div className="flex min-h-0 flex-1 overflow-hidden">

          <ImagePanel
            images={draft.images}
            name={draft.name}
            activeImg={activeImg}
            setActiveImg={setActiveImg}
            isEdit={isEdit}
            onDelete={deleteImage}
            onUpload={handleImageUpload}
          />

          {/* ── Tab Content ── */}
          <div ref={contentRef} className="flex-1 overflow-y-auto px-7 py-6">
            {tab === "details" && (
              <DetailsTab draft={draft} isEdit={isEdit} errors={errors} set={set} categories={categories} />
            )}
            {tab === "variants" && (
              <VariantsTab
                draft={draft}
                isEdit={isEdit}
                errors={errors}
                onChange={changeOptions}
                onAdd={addVariant}
                onUpdate={updateVariant}
                onDelete={deleteVariant}
              />
            )}
            {tab === "specs" && (
              <SpecsTab draft={draft} isEdit={isEdit} errors={errors} onAdd={addSpec} onUpdate={updateSpec} onDelete={deleteSpec}
                fields={applicable.data} failed={applicable.isError} saved={savedSpecs} onFieldValue={changeFieldValue} />
            )}
          </div>
        </div>
      </div>
    </div>,
    document.getElementById("modal-root")!
  );
}
