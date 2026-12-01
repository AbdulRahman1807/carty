import { useMemo, useState } from "react";
import { Package, CheckCircle, AlertTriangle, XCircle, Download, Upload } from "lucide-react";
import { toast } from "react-toastify/unstyled";

import Card from "../../components/ui/Card";
import Button from "../../components/ui/Button";
import ConfirmDialog from "../../components/ui/ConfirmDialog";
import { TableRowSkeleton } from "../../components/ui/Skeleton";

import {
  useProducts,
  useCreateProduct,
  useUpdateProduct,
  useDeleteProduct,
} from "../../hooks/useProduct";

import { useCategories } from "../../hooks/useCategory";

import ProductDataGrid from "../../components/products/ProductDataGrid";
import ProductViewModal from "../../components/products/ProductViewModal";
import ProductImportModal from "../../components/products/ProductImportModal";
import { productToFormValues, type ProductFormValues } from "../../components/products/productForm";
import type { Product } from "../../types/product";
import type { ProductPayload } from "../../services/productService";
import { ProductCsvAPI } from "../../api/productCsv";
import { apiErrorMessage } from "../../utils/apiError";
import { LOW_STOCK_THRESHOLD } from "../../constants";

// The create form's starting values. A constant: the modal resets its draft whenever this
// object changes, so a fresh literal on every render would wipe what's being typed.
const NEW_PRODUCT: ProductFormValues = {
  name: "",
  slug: "",
  description: "",
  status: "active",
  images: [],
  variants: [{ price: "", sku: "", stock: 0 }],
};

export default function AdminProducts() {
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(10);

  /* =========================
     DATA
  ========================= */
  const { data, isLoading } = useProducts(page, pageSize);

  const products = data?.data ?? [];
  const meta = data?.meta;

  const { data: categoriesResponse } = useCategories(1, 100);
  const categories = (categoriesResponse?.data ?? []).map((c) => ({ id: Number(c.id), name: c.name }));

  const createMutation = useCreateProduct();
  const updateMutation = useUpdateProduct();
  const deleteMutation = useDeleteProduct();

  const [isCreateOpen, setIsCreateOpen] = useState(false);
  const [isDeleteOpen, setIsDeleteOpen] = useState(false);
  const [selectedProduct, setSelectedProduct] = useState<Product | null>(null);
  const [isViewOpen, setIsViewOpen] = useState(false);
  const [viewProduct, setViewProduct] = useState<Product | null>(null);
  const [modalMode, setModalMode] = useState<"view" | "edit">("view");
  const [isImportOpen, setIsImportOpen] = useState(false);
  const [isExporting, setIsExporting] = useState(false);
  const viewProductValues = useMemo(() => (viewProduct ? productToFormValues(viewProduct) : null), [viewProduct]);

  // The API reports every validation problem in one comma-separated message: one toast each.
  const toastEach = (err: unknown, fallback: string) =>
    apiErrorMessage(err, fallback).split(",").forEach((msg) => toast.error(msg.trim()));

  const handleCreate = async (payload: ProductPayload) => {
    try {
      await createMutation.mutateAsync(payload);
      toast.success("Product created");
      setIsCreateOpen(false);
    } catch (err: unknown) {
      toastEach(err, "Validation failed");
    }
  };

  const handleUpdate = async (payload: ProductPayload) => {
    if (!payload?.id) {
      toast.error("Missing product ID");
      return;
    }

    try {
      await updateMutation.mutateAsync({ id: Number(payload.id), data: payload });
      toast.success("Product updated");
      setIsViewOpen(false);
      setViewProduct(null);
    } catch (err: unknown) {
      toastEach(err, "Validation failed");
    }
  };

  const handleView = (product: Product) => {
    setViewProduct(product);
    setModalMode("view");
    setIsViewOpen(true);
  };

  const handleEdit = (product: Product) => {
    setViewProduct(product);
    setModalMode("edit");
    setIsViewOpen(true);
  };

  const handleDelete = async () => {
    if (!selectedProduct) return;

    try {
      await deleteMutation.mutateAsync(Number(selectedProduct.id));
      toast.success("Product deleted");
      setIsDeleteOpen(false);
      setSelectedProduct(null);
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Cannot delete product"));
    }
  };

  // Downloads every product as a CSV file, the same columns Import reads.
  const handleExport = async () => {
    setIsExporting(true);
    try {
      const { blob, filename } = await ProductCsvAPI.export();
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = filename;
      link.click();
      // Freed a little later: some browsers start the download after click() returns.
      setTimeout(() => URL.revokeObjectURL(url), 40_000);
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "The export failed"));
    } finally {
      setIsExporting(false);
    }
  };

  const handlePageSizeChange = (newPageSize: number) => {
    setPageSize(newPageSize);
    setPage(1);
  };

  // Statistics for this page of products
  const totalStock = (product: Product) => (product.variants ?? []).reduce((sum, v) => sum + (v.stock ?? 0), 0);
  const activeProducts = products.filter((p) => p.status === "active").length;
  const lowStockProducts = products.filter((p) => {
    const stock = totalStock(p);
    return stock > 0 && stock < LOW_STOCK_THRESHOLD;
  }).length;
  const outOfStockProducts = products.filter((p) => totalStock(p) === 0).length;

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Products</h1>
          <p className="text-sm text-neutral-500 mt-1">
            Manage your product catalog
          </p>
        </div>

        <div className="flex flex-wrap gap-2">
          <Button variant="outline" onClick={handleExport} isLoading={isExporting}>
            <Download className="w-5 h-5" />
            Export
          </Button>
          <Button variant="outline" onClick={() => setIsImportOpen(true)}>
            <Upload className="w-5 h-5" />
            Import
          </Button>
          <Button onClick={() => setIsCreateOpen(true)}>
            <Package className="w-5 h-5" />
            Add Product
          </Button>
        </div>
      </div>

      {meta && (
        <div className="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-primary-500 to-primary-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Total Products</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {meta.total_count}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-primary-50 transition-transform duration-300 group-hover:scale-110">
                <Package className="w-6 h-6 text-primary-600" />
              </div>
            </div>
          </div>

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-emerald-500 to-emerald-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Active</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {activeProducts}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-emerald-50 transition-transform duration-300 group-hover:scale-110">
                <CheckCircle className="w-6 h-6 text-emerald-600" />
              </div>
            </div>
          </div>

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-amber-500 to-amber-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Low Stock</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {lowStockProducts}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-amber-50 transition-transform duration-300 group-hover:scale-110">
                <AlertTriangle className="w-6 h-6 text-amber-600" />
              </div>
            </div>
          </div>

          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-red-500 to-red-400 opacity-80`} />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Out of Stock</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">
                  {outOfStockProducts}
                </p>
              </div>
              <div className="p-3 rounded-xl bg-red-50 transition-transform duration-300 group-hover:scale-110">
                <XCircle className="w-6 h-6 text-red-600" />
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
                {[...Array(Number(pageSize) || 5)].map((_, i) => (
                  <TableRowSkeleton key={i} cols={5} />
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <ProductDataGrid
            autoHeight
            rows={products}
            page={page}
            pageSize={pageSize}
            rowCount={meta?.total_count ?? 0}
            loading={isLoading}
            onPageChange={setPage}
            onPageSizeChange={handlePageSizeChange}
            onEdit={handleEdit}
            onDelete={(product) => {
              setSelectedProduct(product);
              setIsDeleteOpen(true);
            }}
            onView={handleView}
          />
        )}
      </Card>

      <ProductViewModal
        isOpen={isCreateOpen}
        onClose={() => setIsCreateOpen(false)}
        product={NEW_PRODUCT}
        categories={categories}
        initialMode="edit"
        onSave={handleCreate}
      />


      <ConfirmDialog
        isOpen={isDeleteOpen}
        onClose={() => setIsDeleteOpen(false)}
        onConfirm={handleDelete}
        title="Delete Product"
        message={`Delete "${selectedProduct?.name}"? This action cannot be undone.`}
        confirmText="Delete"
        variant="danger"
        isLoading={deleteMutation.isPending}
      />

      <ProductViewModal
        isOpen={isViewOpen}
        onClose={() => {
          setIsViewOpen(false);
          setViewProduct(null);
        }}
        product={viewProductValues}
        categories={categories}
        initialMode={modalMode}
        onSave={handleUpdate}
      />

      <ProductImportModal isOpen={isImportOpen} onClose={() => setIsImportOpen(false)} onExport={handleExport} />
    </div>
  );
}