import type { Product as ApiProduct, ProductAttribute } from "../../types/product";
import { toImageData } from "../../utils/images";

// The product form's model (ProductViewModal) and how an API product becomes one.

export type Variant = {
  id?: number;
  name?: string;
  price: string;
  /** The printed MRP as typed; empty for none. */
  mrp: string;
  sku: string;
  /** Empty while the field is being edited. */
  stock: number | "";
  /** A saved variant's stock when the form opened: the server keeps sales made since (StockEdit). */
  stock_was?: number;
  _destroy?: boolean;
};

export type ImageItem = {
  id?: number;
  url: string;
  thumbnail_url?: string;
  /** A photo chosen in the form and not uploaded yet; `url` is then its preview. */
  file?: File;
};

/** The product as the form edits it (prices as typed text). */
export type ProductFormValues = {
  id?: number;
  name: string;
  description?: string;
  slug: string;
  status: string;
  images: (string | ImageItem)[];
  category?: { id?: number; name: string };
  category_id?: number;
  /** A GST rate as a fraction ("0.18"); empty for the store's default. */
  gst_rate?: string;
  hsn_code?: string;
  variants?: Variant[];
  /** What the variants are chosen by, e.g. ["Colour", "Size"]; the form always has two boxes. */
  option_names?: string[];
  product_attributes?: ProductAttribute[];
};

/** A product from the API, in the form's shape. */
export const productToFormValues = (product: ApiProduct): ProductFormValues => ({
  id: Number(product.id),
  name: product.name,
  description: product.description,
  slug: product.slug,
  status: product.status,
  images: (product.images ?? []).flatMap((image) => {
    const data = toImageData(image);
    return data ? [{ id: data.id === undefined ? undefined : Number(data.id), url: data.url, thumbnail_url: data.thumbnail_url }] : [];
  }),
  category: product.category ? { id: Number(product.category.id), name: product.category.name } : undefined,
  category_id: product.category_id ? Number(product.category_id) : undefined,
  gst_rate: product.gst_rate == null ? "" : String(Number(product.gst_rate)),
  hsn_code: product.hsn_code ?? "",
  variants: product.variants.map((variant) => ({
    id: variant.id === undefined ? undefined : Number(variant.id),
    name: variant.name,
    price: String(variant.price ?? ""),
    mrp: variant.mrp == null ? "" : String(variant.mrp),
    sku: variant.sku,
    stock: variant.stock,
  })),
  option_names: product.option_names ?? [],
  product_attributes: product.product_attributes,
});
