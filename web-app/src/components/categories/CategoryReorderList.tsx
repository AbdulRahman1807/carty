import { useMemo } from "react";
import {
  DndContext,
  KeyboardSensor,
  PointerSensor,
  closestCenter,
  useSensor,
  useSensors,
  type DragEndEvent,
  type Modifier,
} from "@dnd-kit/core";
import { SortableContext, arrayMove, sortableKeyboardCoordinates, useSortable, verticalListSortingStrategy } from "@dnd-kit/sortable";
import { CSS } from "@dnd-kit/utilities";
import { GripVertical } from "lucide-react";
import { toast } from "react-toastify/unstyled";

import type { Category } from "../../api/category";
import { useReorderCategories } from "../../hooks/useCategory";
import { apiErrorMessage } from "../../utils/apiError";
import { thumbnailUrl } from "../../utils/images";

type ListContext = {
  childrenOf: Map<number | null, Category[]>;
  busy: boolean;
  move: (parentId: number | null, ids: number[]) => void;
};

// Rows only move up and down.
const verticalOnly: Modifier = ({ transform }) => ({ ...transform, x: 0 });

/**
 * The Reorder view: the store's categories as a tree, each parent's in their arranged order. Dragging a
 * row by its handle (or Space, then the arrow keys) moves it among its siblings, sub-categories
 * and all; the new order is saved straight away.
 */
export default function CategoryReorderList({ categories }: { categories: Category[] }) {
  const reorder = useReorderCategories();

  const childrenOf = useMemo(() => {
    const ids = new Set(categories.map((c) => c.id));
    const groups = new Map<number | null, Category[]>();
    for (const category of categories) {
      const parent = category.parent_id != null && ids.has(category.parent_id) ? category.parent_id : null;
      groups.set(parent, [...(groups.get(parent) ?? []), category]);
    }
    for (const group of groups.values()) group.sort((a, b) => a.position - b.position || a.name.localeCompare(b.name));
    return groups;
  }, [categories]);

  const move = (parentId: number | null, ids: number[]) =>
    reorder.mutate(
      { parentId, ids },
      { onError: (err) => toast.error(apiErrorMessage(err, "Couldn't save the new order")) }
    );

  const context: ListContext = { childrenOf, busy: reorder.isPending, move };

  if (categories.length === 0) {
    return <p className="px-4 py-10 text-center text-sm text-slate-500">No categories yet.</p>;
  }

  return (
    <div>
      <div className="flex items-center gap-4 px-4 py-3 bg-slate-50 border-b border-slate-200 text-xs font-bold uppercase tracking-wider text-slate-500">
        <span className="w-5" aria-hidden="true" />
        <span className="flex-1">Category</span>
        <span className="w-24">Status</span>
      </div>
      <SiblingGroup parentId={null} depth={0} context={context} />
      <p className="px-4 py-3 text-xs text-slate-500">
        Drag <GripVertical className="inline w-3.5 h-3.5 -mt-0.5" aria-hidden="true" /> to change the order. The home page shows
        the top-level categories in this order.
      </p>
    </div>
  );
}

function SiblingGroup({ parentId, depth, context }: { parentId: number | null; depth: number; context: ListContext }) {
  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 4 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates })
  );
  const siblings = context.childrenOf.get(parentId) ?? [];
  if (siblings.length === 0) return null;
  const ids = siblings.map((c) => c.id);

  const handleDragEnd = ({ active, over }: DragEndEvent) => {
    if (!over || active.id === over.id) return;
    context.move(parentId, arrayMove(ids, ids.indexOf(Number(active.id)), ids.indexOf(Number(over.id))));
  };

  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter} modifiers={[verticalOnly]} onDragEnd={handleDragEnd}>
      <SortableContext items={ids} strategy={verticalListSortingStrategy}>
        {siblings.map((category) => (
          <SortableRow key={category.id} category={category} depth={depth} context={context} />
        ))}
      </SortableContext>
    </DndContext>
  );
}

function SortableRow({ category, depth, context }: { category: Category; depth: number; context: ListContext }) {
  const { attributes, listeners, setNodeRef, setActivatorNodeRef, transform, transition, isDragging } = useSortable({
    id: category.id,
    disabled: context.busy,
  });
  const image = thumbnailUrl(category.image) ?? category.image_url;

  return (
    <div
      ref={setNodeRef}
      style={{ transform: CSS.Translate.toString(transform), transition }}
      className={isDragging ? "relative z-10 bg-white shadow-lg ring-1 ring-primary-200 rounded-lg" : undefined}
    >
      <div className="flex items-center gap-4 px-4 py-3 border-b border-slate-100 bg-white hover:bg-slate-50 transition-colors">
        <button
          type="button"
          ref={setActivatorNodeRef}
          {...attributes}
          {...listeners}
          aria-label={`Drag to reorder ${category.name}`}
          className="w-5 shrink-0 touch-none text-slate-400 hover:text-slate-600 cursor-grab active:cursor-grabbing disabled:cursor-wait disabled:opacity-40"
          style={{ marginLeft: depth * 24 }}
        >
          <GripVertical className="w-5 h-5" />
        </button>

        <span className="flex flex-1 min-w-0 items-center gap-3">
          {image ? (
            <img src={image} alt="" loading="lazy" className="w-10 h-10 shrink-0 rounded-lg object-cover shadow-sm" />
          ) : (
            <span className="w-10 h-10 shrink-0 rounded-lg bg-gradient-to-br from-neutral-100 to-neutral-200 text-xs flex items-center justify-center text-neutral-500 font-medium">
              No Img
            </span>
          )}
          <span className="font-semibold text-neutral-900 truncate">{category.name || "Untitled"}</span>
        </span>

        <span className="w-24">
          <span
            className={`inline-flex items-center px-2.5 py-1 rounded-full text-xs font-semibold border ${
              category.is_active ? "bg-green-100 text-green-700 border-green-200" : "bg-neutral-100 text-neutral-600 border-neutral-200"
            }`}
          >
            {category.is_active ? "Active" : "Inactive"}
          </span>
        </span>
      </div>

      <SiblingGroup parentId={category.id} depth={depth + 1} context={context} />
    </div>
  );
}
