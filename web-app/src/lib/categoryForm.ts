import type { CategoryPayload } from '../api/category';

// A category's fields as the API takes them: multipart, so a photo can go with them. A field left
// undefined is not sent and stays as it is; a parent of null is sent empty, which the server
// reads as the top level (leaving it out would keep the old parent).
export function categoryFormData(payload: Partial<CategoryPayload>): FormData {
  const fd = new FormData();
  if (payload.name !== undefined) fd.append('category[name]', payload.name);
  if (payload.parent_id !== undefined) fd.append('category[parent_id]', payload.parent_id === null ? '' : String(payload.parent_id));
  if (payload.is_active !== undefined) fd.append('category[is_active]', String(payload.is_active));
  if (payload.image) fd.append('category[image]', payload.image);
  if (payload.remove_image !== undefined) fd.append('category[remove_image]', String(payload.remove_image));
  return fd;
}

type TreeNode = { id: number; parent_id?: number | null };

// The categories a category can be moved under: all but itself and those under it, at any depth.
// The store refuses those too: a loop has no top, so the admin's category tree would lose it.
export function parentChoices<T extends TreeNode>(categories: T[], id: number | undefined): T[] {
  if (id === undefined) return categories;
  const inside = new Set([id]);
  for (let grew = true; grew; ) {
    grew = false;
    for (const category of categories) {
      if (category.parent_id != null && inside.has(category.parent_id) && !inside.has(category.id)) {
        inside.add(category.id);
        grew = true;
      }
    }
  }
  return categories.filter((category) => !inside.has(category.id));
}
