import { useState } from "react";
import { Plus, Layers, CheckCircle, Clock, ArrowUpDown } from "lucide-react";
import { toast } from "react-toastify/unstyled";

import Card from "../../components/ui/Card";
import Button from "../../components/ui/Button";

import ConfirmDialog from "../../components/ui/ConfirmDialog";
import Modal from "../../components/ui/Modal";
import { TableRowSkeleton } from "../../components/ui/Skeleton";

import {
  useCategories,
  useAllCategories,
  useCreateCategory,
  useUpdateCategory,
  useDeleteCategory,
} from "../../hooks/useCategory";

import CategoryModal from "../../components/categories/CategoryModal";
import type { Category, CategoryPayload } from "../../api/category";

/** A category from the API, with its picture as the form's list of images. */
type CategoryRow = Category & { images: string[] };
import CategoryDataGrid from "../../components/categories/CategoryDataGrid";
import CategoryReorderList from "../../components/categories/CategoryReorderList";
import { apiErrorMessage } from '../../utils/apiError';
import type { CategoryFormValues } from "../../components/categories/CategoryModal";

// One object for the Add category form: a new object each render would reset what's typed.
const NEW_CATEGORY: CategoryFormValues = {
  name: "",
  slug: "",
  is_active: true,
  parent_id: null,
  images: [],
};

export default function AdminCategories() {
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(10);

  const { data, isLoading } = useCategories(page, pageSize);
  // Every category: for the counts, the parent picker and the Reorder view.
  const { data: allCategories = [] } = useAllCategories();
  const [isViewOpen, setIsViewOpen] = useState(false);
  const [isReorderOpen, setIsReorderOpen] = useState(false);

  // In the form's shape (one picture as a list), in the store's arranged order.
  const categories: CategoryRow[] = (data?.data ?? []).map((c) => ({ ...c, images: c.image_url ? [c.image_url] : [] }));
  const meta = data?.meta;
  const activeCategoryCount = allCategories.filter((category) => category.is_active).length;
  const inactiveCategoryCount = allCategories.length - activeCategoryCount;

  const createMutation = useCreateCategory();
  const updateMutation = useUpdateCategory();
  const deleteMutation = useDeleteCategory();

  const [isCreateOpen, setIsCreateOpen] = useState(false);
  const [isEditOpen, setIsEditOpen] = useState(false);
  const [isDeleteOpen, setIsDeleteOpen] = useState(false);
  const [selectedCategory, setSelectedCategory] = useState<CategoryRow | null>(null);

  // The form stays open until these resolve true, and closes itself then.
  const handleCreate = async (payload: CategoryPayload) => {
    try {
      await createMutation.mutateAsync(payload);
      toast.success("Category created");
      return true;
    } catch (err: unknown) {
      // One toast per validation problem (the API joins them with commas).
      apiErrorMessage(err, "Validation failed").split(",").forEach((msg) => toast.error(msg.trim()));
      return false;
    }
  };

  const handleUpdate = async (payload: Partial<CategoryPayload>) => {
    if (!selectedCategory) return false;

    try {
      await updateMutation.mutateAsync({
        id: selectedCategory.id,
        payload,
      });
      toast.success("Category updated");
      return true;
    } catch (err: unknown) {
      // One toast per validation problem (the API joins them with commas).
      apiErrorMessage(err, "Validation failed").split(",").forEach((msg) => toast.error(msg.trim()));
      return false;
    }
  };

  const handleDelete = async () => {
    if (!selectedCategory) return;

    try {
      await deleteMutation.mutateAsync(selectedCategory.id);
      toast.success("Category deleted");
      setIsDeleteOpen(false);
      setSelectedCategory(null);
    } catch (error: unknown) {
        toast.error(apiErrorMessage(error, "Failed to delete category"));
      }
  };

  const handlePageSizeChange = (newPageSize: number) => {
    setPageSize(newPageSize);
    setPage(1); // Reset to first page when page size changes
  };

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Categories</h1>
          <p className="text-sm text-neutral-500 mt-1">
            Manage product categories and hierarchy
          </p>
        </div>

        <div className="flex flex-wrap gap-2">
          <Button variant="outline" onClick={() => setIsReorderOpen(true)}>
            <ArrowUpDown className="w-5 h-5" />
            Reorder
          </Button>
          <Button onClick={() => setIsCreateOpen(true)}>
            <Plus className="w-5 h-5" />
            Add Category
          </Button>
        </div>
      </div>

      {meta && (
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-amber-500 to-amber-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Total Categories</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {meta.total_count}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-amber-50 transition-transform duration-300 group-hover:scale-110">
                <Layers className="w-6 h-6 text-amber-600" />
              </div>
            </div>
          </div>

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-emerald-500 to-emerald-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Active Categories</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {activeCategoryCount}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-emerald-50 transition-transform duration-300 group-hover:scale-110">
                <CheckCircle className="w-6 h-6 text-emerald-600" />
              </div>
            </div>
          </div>

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-neutral-500 to-neutral-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Inactive Categories</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {inactiveCategoryCount}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-neutral-100 transition-transform duration-300 group-hover:scale-110">
                <Clock className="w-6 h-6 text-neutral-600" />
              </div>
            </div>
          </div>
        </div>
      )}

      <Card padding="none">
        {isLoading ? (
          <div className="p-6">
            <table className="w-full">
              <tbody>
                {[...Array(5)].map((_, i) => (
                  <TableRowSkeleton key={i} cols={5} />
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <CategoryDataGrid
            rows={categories}
            page={page}
            pageSize={pageSize}
            rowCount={meta?.total_count ?? 0}
            loading={isLoading}
            onPageChange={setPage}
            onPageSizeChange={handlePageSizeChange}
            onEdit={(cat) => {
              setSelectedCategory({
                ...cat,
                images: cat.image_url ? [cat.image_url] : [],
              });
              setIsEditOpen(true);
            }}
            onDelete={(cat) => {
              setSelectedCategory({ ...cat, images: cat.image_url ? [cat.image_url] : [] });
              setIsDeleteOpen(true);
            }}
            onView={(cat) => {
              setSelectedCategory({
                ...cat,
                images: cat.image_url ? [cat.image_url] : [],
              });
              setIsViewOpen(true);
            }}
          />
        )}
      </Card>

      <CategoryModal
        category={NEW_CATEGORY}
        isOpen={isCreateOpen}
        onClose={() => setIsCreateOpen(false)}
        onSave={handleCreate}
        categories={allCategories}
        initialMode="edit"
      />

      <CategoryModal
        category={selectedCategory}
        isOpen={isEditOpen}
        onClose={() => {
          setIsEditOpen(false);
          setSelectedCategory(null);
        }}
        onSave={handleUpdate}
        categories={allCategories}
        initialMode="edit"
      />

      <CategoryModal
        category={selectedCategory}
        isOpen={isViewOpen}
        onClose={() => {
          setIsViewOpen(false);
          setSelectedCategory(null);
        }}
        onSave={handleUpdate}
        categories={allCategories}
        initialMode="view"
      />

      <Modal isOpen={isReorderOpen} onClose={() => setIsReorderOpen(false)} title="Reorder categories" size="lg">
        <CategoryReorderList categories={allCategories} />
      </Modal>

      <ConfirmDialog
        isOpen={isDeleteOpen}
        onClose={() => setIsDeleteOpen(false)}
        onConfirm={handleDelete}
        title="Delete Category"
        message={`Delete "${selectedCategory?.name}"?`}
        confirmText="Delete"
        variant="danger"
        isLoading={deleteMutation.isPending}
      />
    </div>
  );
}