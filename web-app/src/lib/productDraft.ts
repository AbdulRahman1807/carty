import { z } from "zod";
import type { ImageItem, ProductFormValues, Variant } from "../components/products/productForm";
import type { ProductPayload } from "../services/productService";
import type { ProductField } from "../api/productFields";
import type { ProductAttribute } from "../types/product";
import { OPTION_SEPARATOR, optionValues } from "./productVariants";
import { storedValue } from "./specFields";

/**
 * The rules of the admin product form (ProductViewModal) that need no screen: what makes a
 * product valid to save, which tab a problem is on, and what is sent to the API. The modal and
 * its tabs only keep state and call these.
 */

export type DraftProduct = Omit<ProductFormValues, "images"> & {
  images: ImageItem[];
};

export type ProductTab = "details" | "variants" | "specs";
export type ValidationErrors = Record<string, string>;

const variantSchema = z.object({
  id: z.number().optional(),
  name: z.string().optional(),
  price: z
    .string()
    .min(1, "Price is required")
    // Rupees with at most two decimals (whole paise), above zero.
    .refine((v) => /^\d+(\.\d{1,2})?$/.test(v.trim()) && Number(v) > 0, {
      message: "Enter a price above ₹0 with at most two decimals",
    }),
  mrp: z
    .string()
    .refine((v) => v.trim() === "" || (/^\d+(\.\d{1,2})?$/.test(v.trim()) && Number(v) > 0), {
      message: "Enter the MRP in rupees with at most two decimals, or leave it empty",
    }),
  sku: z.string().min(1, "SKU is required"),
  // An empty box means none in stock (it is sent as 0).
  stock: z
    .union([z.number(), z.string()])
    .refine(
      (v) => {
        if (v === "") return true;
        const n = typeof v === "string" ? parseInt(v, 10) : v;
        return !isNaN(n) && n >= 0;
      },
      { message: "Stock must be ≥ 0" }
    ),
  _destroy: z.boolean().optional(),
}).refine((v) => v.mrp.trim() === "" || v.price.trim() === "" || Number(v.price) <= Number(v.mrp), {
  message: "The price can't be more than the MRP",
  path: ["price"],
});

const productSchema = z.object({
  name: z.string().min(1, "Name is required").min(3, "At least 3 characters"),
  status: z.enum(["active", "inactive", "draft"] as const, {
    message: "Select a valid status",
  }),
  description: z
    .string()
    .max(2000, "Max 2000 characters")
    .optional()
    .or(z.literal("")),
  // Required unless the product is a draft (checked below).
  category_id: z.number().positive("Select a category").optional(),
  variants: z
    .array(variantSchema)
    .superRefine((variants, ctx) => {
      // SKUs are unique across the store; two variants of one product can't share one either.
      const seen = new Set<string>();
      variants.forEach((variant, index) => {
        const sku = variant.sku.trim();
        if (sku && seen.has(sku)) ctx.addIssue({ code: "custom", path: [index, "sku"], message: "Another variant already uses this SKU" });
        seen.add(sku);
      });
    })
    .optional(),
  option_names: z.array(z.string().max(30, "At most 30 characters")).optional(),
}).superRefine((product, ctx) => {
  // What the variants are chosen by (the server checks the same): both names or neither, and then
  // each variant is named by its two choices, none the same as another's.
  const optionNames = (product.option_names ?? []).map((name) => name.trim()).filter(Boolean);
  if (optionNames.length === 1) {
    ctx.addIssue({ code: "custom", path: ["option_names"], message: "Name both options, or leave both empty" });
  }
  if (optionNames.length === 2) {
    const pattern = optionNames.map((name) => `<${name}>`).join(OPTION_SEPARATOR);
    const seen = new Set<string>();
    (product.variants ?? []).forEach((variant, index) => {
      const values = optionValues(variant.name);
      if (values.length !== 2 || values.some((value) => value === "")) {
        ctx.addIssue({ code: "custom", path: ["variants", index, "name"], message: `Name it like ${pattern}` });
        return;
      }
      const key = values.join(OPTION_SEPARATOR).toLowerCase();
      if (seen.has(key)) ctx.addIssue({ code: "custom", path: ["variants", index, "name"], message: "Another variant is the same choice" });
      seen.add(key);
    });
  }
  // A draft is saved part-way: the category and variants can come later.
  if (product.status !== "draft" && !product.category_id) {
    ctx.addIssue({ code: "custom", path: ["category_id"], message: "Category is required" });
  }
  if (product.status !== "draft" && !product.variants?.length) {
    ctx.addIssue({ code: "custom", path: ["variants"], message: "Add at least one variant, or save as a draft" });
  }
});

/** A variant row nothing has been typed into (an empty stock box is the default). */
export const isBlankVariant = (v: Variant) =>
  !v.id && !v.name?.trim() && !v.sku.trim() && !v.price.trim() && !v.mrp.trim() && (v.stock === 0 || v.stock === "");

// Specifications ("Warranty: 1 year"). The same limits as the server (Product, ProductAttribute).
export const MAX_SPECIFICATIONS = 30;
const specificationSchema = z.object({
  key: z.string().trim().min(1, "Name is required").max(60, "At most 60 characters"),
  value: z.string().trim().min(1, "Value is required").max(250, "At most 250 characters"),
});
const specificationsSchema = z
  .array(specificationSchema)
  .max(MAX_SPECIFICATIONS, `At most ${MAX_SPECIFICATIONS} specifications`)
  .superRefine((specs, ctx) => {
    const seen = new Set<string>();
    specs.forEach((spec, index) => {
      const name = spec.key.trim().replace(/\s+/g, " ").toLowerCase();
      if (name && seen.has(name)) ctx.addIssue({ code: "custom", path: [index, "key"], message: "This name is already listed" });
      seen.add(name);
    });
  });

/** The specifications shown in the form: removed ones are kept (to send _destroy) but hidden. */
export const visibleSpecs = (draft: { product_attributes?: ProductAttribute[] }) =>
  (draft.product_attributes ?? []).map((a, i) => ({ ...a, _realIdx: i })).filter((a) => !a._destroy);

/** The variants shown in the form, with their index in draft.variants. */
export const visibleVariants = (draft: { variants?: Variant[] }) =>
  (draft.variants ?? []).map((v, i) => ({ ...v, _realIdx: i })).filter((v) => !v._destroy);

const toImageItem = (img: string | ImageItem): ImageItem =>
  typeof img === "string" ? { url: img } : img;

/** The product as the form starts editing it, each saved variant remembering the stock it opened with. */
export const draftFromProduct = (product: ProductFormValues): DraftProduct => ({
  ...product,
  images: (product.images ?? []).map(toImageItem),
  variants: product.variants?.map((v) => (v.id && typeof v.stock === "number" ? { ...v, stock_was: v.stock } : v)),
});

/**
 * The problems that stop the draft from being saved, keyed by field path ("variants.0.price",
 * "specs.1.key"), each field's first problem only, and the tab the first one is on. No errors:
 * the draft can be saved.
 */
export const validateDraft = (target: DraftProduct, fields: ProductField[] = []): { errors: ValidationErrors; firstTab: ProductTab } => {
  const catId = target.category_id ?? target.category?.id;
  const result = productSchema.safeParse({
    name: target.name,
    status: target.status,
    description: target.description ?? "",
    category_id: catId ? Number(catId) : undefined,
    variants: target.variants?.filter((v) => !v._destroy),
    option_names: target.option_names ?? [],
  });
  const specs = specificationsSchema.safeParse(visibleSpecs(target).map(({ key, value }) => ({ key, value })));
  const issues = [
    ...(result.success ? [] : result.error.issues),
    ...(specs.success ? [] : specs.error.issues.map((i) => ({ ...i, path: ["specs", ...i.path] }))),
  ];
  // A number field takes digits only; the other kinds can't be typed wrong.
  visibleSpecs(target).forEach((spec, index) => {
    const field = fields.find((each) => each.id === spec.product_field_id);
    if (field?.kind === "number" && storedValue(field, spec.value) === null) {
      issues.push({ code: "custom", path: ["specs", index, "value"], message: "Enter a number, without the unit", input: spec.value });
    }
  });
  const errors: ValidationErrors = {};
  issues.forEach((i) => {
    const k = i.path.join(".");
    if (!errors[k]) errors[k] = i.message;
  });
  const first = issues[0]?.path[0];
  const firstTab: ProductTab = first === "specs" ? "specs" : first === "variants" || first === "option_names" ? "variants" : "details";
  return { errors, firstTab };
};

/**
 * The draft as it is saved; `status` overrides the chosen status ("Save as draft"). A draft
 * doesn't need variants yet: variant rows left empty are dropped, not refused.
 */
export const draftToSave = (draft: DraftProduct, status?: string): DraftProduct => {
  const nextStatus = status ?? draft.status;
  return {
    ...draft,
    status: nextStatus,
    variants: nextStatus === "draft" ? draft.variants?.filter((v) => !isBlankVariant(v)) : draft.variants,
  };
};

/** What is sent to the API to save the draft, with the photos added and removed since it opened. */
export const productPayload = (toSave: DraftProduct, newFiles: File[], deletedImageIds: number[]): ProductPayload => {
  const orderedIds = toSave.images
    .map((i) => i.id)
    .filter((id): id is number => typeof id === "number");
  const payload: ProductPayload = {
    ...toSave,
    images: newFiles.length ? newFiles : undefined,
    delete_image_ids: deletedImageIds.length ? deletedImageIds : undefined,
    image_order_ids: orderedIds,
  };
  if (toSave.variants?.length) {
    payload.variants_attributes = toSave.variants.map((v) => ({
      id: v.id,
      name: v.name ?? "Default",
      sku: v.sku,
      price: v.price === "" ? undefined : v.price.trim(),
      // Sent even when empty, so clearing the field clears the MRP.
      mrp: v.mrp.trim(),
      stock: v.stock === "" ? 0 : v.stock,
      ...(v.stock_was === undefined ? {} : { stock_was: v.stock_was }),
      _destroy: v._destroy ?? false,
    }));
  }
  // Rows never saved and then removed, or left completely empty, aren't sent.
  payload.product_attributes_attributes = (toSave.product_attributes ?? [])
    .filter((a) => a.id || (!a._destroy && (a.key.trim() || a.value.trim())))
    // A field value is sent without its name: the server takes the field's, so a field renamed
    // since the form opened doesn't turn it into an ordinary specification.
    .map((a) => ({
      id: a.id,
      ...(a.product_field_id ? {} : { key: a.key.trim() }),
      value: a.value.trim(),
      ...(a.product_field_id ? { product_field_id: a.product_field_id } : {}),
      _destroy: a._destroy ?? false,
    }));
  delete payload.product_attributes;
  payload.option_names = (toSave.option_names ?? []).map((name) => name.trim()).filter(Boolean);
  return { ...payload, id: toSave.id };
};

/** "Colour: Black, Navy · Size: M, L": what shoppers will be offered, read from the variant names. */
export const optionPreview = (draft: DraftProduct): string => {
  const optionNames = (draft.option_names ?? []).map((name) => name.trim());
  if (!optionNames[0] || !optionNames[1]) return "";
  const variants = visibleVariants(draft);
  return optionNames.slice(0, 2).map((name, slot) => {
    const choices = [...new Set(variants.map((v) => optionValues(v.name)[slot]).filter(Boolean))];
    return `${name}: ${choices.join(", ") || "none yet"}`;
  }).join(" · ");
};
