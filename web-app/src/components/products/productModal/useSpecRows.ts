import type { Dispatch, SetStateAction } from "react";
import type { ProductField } from "../../../api/productFields";
import type { DraftProduct, ValidationErrors } from "../../../lib/productDraft";
import { adoptSpecs, setFieldValue } from "../../../lib/specFields";
import type { ProductAttribute } from "../../../types/product";

interface Args {
  setDraft: Dispatch<SetStateAction<DraftProduct | null>>;
  setErrors: Dispatch<SetStateAction<ValidationErrors>>;
  clearErr: (field: string) => void;
  /** The fields of the product's category. */
  fields: ProductField[];
  /** The specifications as the product has them saved. */
  savedSpecs: ProductAttribute[];
}

/** The product form's changes to its specifications. */
export function useSpecRows({ setDraft, setErrors, clearErr, fields, savedSpecs }: Args) {
  const addSpec = () =>
    setDraft((p) => p ? { ...p, product_attributes: [...(p.product_attributes ?? []), { key: "", value: "" }] } : p);

  const updateSpec = (idx: number, part: "key" | "value", val: string, visIdx: number) => {
    setDraft((p) =>
      p ? { ...p, product_attributes: p.product_attributes?.map((a, i) => i === idx ? { ...a, [part]: val } : a) } : p
    );
    clearErr(`specs.${visIdx}.${part}`);
  };

  // A saved row is kept, marked for removal; a new one just goes.
  const deleteSpec = (idx: number) =>
    setDraft((p) => {
      if (!p?.product_attributes) return p;
      const spec = p.product_attributes[idx];
      if (spec.id) return { ...p, product_attributes: p.product_attributes.map((a, i) => i === idx ? { ...a, _destroy: true } : a) };
      return { ...p, product_attributes: p.product_attributes.filter((_, i) => i !== idx) };
    });

  const changeFieldValue = (field: ProductField, value: string) => {
    setDraft((p) => p ? { ...p, product_attributes: setFieldValue(adoptSpecs(p.product_attributes ?? [], fields, savedSpecs), field, value) } : p);
    setErrors({});
  };

  return { addSpec, updateSpec, deleteSpec, changeFieldValue };
}
