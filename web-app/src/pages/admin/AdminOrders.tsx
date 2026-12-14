import { useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Package, Plus, Clock, CheckCircle, TrendingUp } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import Card from "../../components/ui/Card";
import Modal from "../../components/ui/Modal";
import { TableRowSkeleton } from "../../components/ui/Skeleton";
import Spinner from "../../components/ui/Spinner";

import { useOrders, useUpdateOrder, useCreateOrder } from "../../hooks/useOrder";
import OrderDataGrid from "../../components/orders/OrderDataGrid";
import OrderDetailsModal from "../../components/orders/OrderDetailsModal";
import AddOrderModal from "../../components/orders/AddOrderModal";
import OrderAPI, { Order, type OrderSummary, type StatusChange } from "../../api/order";
import { apiErrorMessage } from "../../utils/apiError";
import { formatPaise, sumPaise, toPaise } from "../../lib/money";

export default function AdminOrders() {
    const [page, setPage] = useState(1);
    const [pageSize, setPageSize] = useState(10);
    const queryClient = useQueryClient();
    // The list row opened (for the title), then the whole order once it has loaded.
    const [openedRow, setOpenedRow] = useState<OrderSummary | null>(null);
    const [selectedOrder, setSelectedOrder] = useState<Order | null>(null);
    const openedId = useRef<number | null>(null);
    const [isDetailsOpen, setIsDetailsOpen] = useState(false);
    const [isAddOpen, setIsAddOpen] = useState(false);

    const { data, isLoading } = useOrders(page, pageSize);
    const orders = data?.data ?? [];
    const meta = data?.meta;

    const updateMutation = useUpdateOrder();
    const createMutation = useCreateOrder();

    // Whether the server took the change: a form keeps what was typed until it has.
    const handleUpdateStatus = async (change: StatusChange): Promise<boolean> => {
        if (!selectedOrder) return false;
        try {
            const updated = await updateMutation.mutateAsync({ id: selectedOrder.id, payload: change });
            toast.success(`Order ${change.status.replace(/_/g, " ")}`);
            // The server's copy carries the new status and what can come next.
            if (updated) setSelectedOrder(updated);
            return true;
        } catch (error) {
            toast.error(apiErrorMessage(error, "Failed to update status"));
            return false;
        }
    };

    // After a return is approved, declined or received: fresh order (statuses, refunds) and list.
    const reloadSelectedOrder = async () => {
        if (!selectedOrder) return;
        queryClient.invalidateQueries({ queryKey: ["orders"] });
        try {
            const res = await OrderAPI.get(selectedOrder.id);
            if (res.data) setSelectedOrder(res.data);
        } catch {
            // The list refresh above still shows the new state.
        }
    };

    // The list carries one line per order; the details window needs the whole order.
    const viewOrder = async (row: OrderSummary) => {
        openedId.current = row.id;
        setOpenedRow(row);
        setSelectedOrder(null);
        setIsDetailsOpen(true);
        try {
            const res = await OrderAPI.get(row.id);
            if (openedId.current !== row.id) return; // closed, or another order opened meanwhile
            if (!res.data) throw new Error(res.message);
            setSelectedOrder(res.data);
        } catch (error) {
            if (openedId.current !== row.id) return;
            toast.error(apiErrorMessage(error, "The order couldn't be loaded"));
            closeDetails();
        }
    };

    const closeDetails = () => {
        openedId.current = null;
        setIsDetailsOpen(false);
    };

    const handlePageSizeChange = (newPageSize: number) => {
        setPageSize(newPageSize);
        setPage(1);
    };

    // Stats calculation: prefer authoritative server-side aggregates from meta, falling back to page calculation
    const totalOrders = meta?.total_count ?? 0;
    const pendingOrders = meta?.pending_count ?? orders.filter(o => o?.status === "pending").length;
    const completedOrders = meta?.completed_count ?? orders.filter(o => o?.status === "delivered").length;
    const totalRevenuePaise = meta?.total_revenue != null
        ? toPaise(meta.total_revenue)
        : sumPaise(orders.filter(o => o?.payment_status === "paid").map(o => o.total));

    return (
        <div className="space-y-6">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
                <div>
                    <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Orders</h1>
                    <p className="text-sm text-neutral-500 mt-1">
                        Manage customer orders and fulfillment
                    </p>
                </div>
                <button
                    onClick={() => setIsAddOpen(true)}
                    className="group relative inline-flex items-center justify-center gap-2 px-6 py-2.5 font-bold text-white transition-all duration-300 bg-secondary-600 rounded-xl hover:bg-secondary-500 hover:shadow-lg hover:shadow-secondary-500/20 hover:-translate-y-0.5 active:translate-y-0"
                >
                    <Plus className="w-5 h-5 transition-transform duration-300 group-hover:rotate-90" />
                    <span>Create order</span>
                </button>
            </div>

            {/* Stats Cards */}
            <div className="grid grid-cols-1 md:grid-cols-4 gap-4">
                <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
                    <div className={`absolute top-0 left-0 right-0 h-1 bg-linear-to-r from-secondary-500 to-secondary-400 opacity-80`} />
                    <div className="flex items-start justify-between">
                        <div>
                            <p className="text-sm font-medium text-neutral-500 mb-1">Total Orders</p>
                            <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">{totalOrders}</p>
                        </div>
                        <div className="p-3 rounded-xl bg-secondary-50 transition-transform duration-300 group-hover:scale-110">
                            <Package className="w-6 h-6 text-secondary-600" />
                        </div>
                    </div>
                </div>

                <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
                    <div className={`absolute top-0 left-0 right-0 h-1 bg-linear-to-r from-neutral-500 to-neutral-400 opacity-80`} />
                    <div className="flex items-start justify-between">
                        <div>
                            <p className="text-sm font-medium text-neutral-500 mb-1">Awaiting payment</p>
                            <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">{pendingOrders}</p>
                        </div>
                        <div className="p-3 rounded-xl bg-neutral-100 transition-transform duration-300 group-hover:scale-110">
                            <Clock className="w-6 h-6 text-neutral-600" />
                        </div>
                    </div>
                </div>

                <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
                    <div className={`absolute top-0 left-0 right-0 h-1 bg-linear-to-r from-emerald-500 to-emerald-400 opacity-80`} />
                    <div className="flex items-start justify-between">
                        <div>
                            <p className="text-sm font-medium text-neutral-500 mb-1">Completed</p>
                            <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">{completedOrders}</p>
                        </div>
                        <div className="p-3 rounded-xl bg-emerald-50 transition-transform duration-300 group-hover:scale-110">
                            <CheckCircle className="w-6 h-6 text-emerald-600" />
                        </div>
                    </div>
                </div>

                <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
                    <div className={`absolute top-0 left-0 right-0 h-1 bg-linear-to-r from-indigo-500 to-indigo-400 opacity-80`} />
                    <div className="flex items-start justify-between">
                        <div>
                            <p className="text-sm font-medium text-neutral-500 mb-1">Revenue from paid orders</p>
                            <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">{formatPaise(totalRevenuePaise, { showPaise: true })}</p>
                        </div>
                        <div className="p-3 rounded-xl bg-indigo-50 transition-transform duration-300 group-hover:scale-110">
                            <TrendingUp className="w-6 h-6 text-indigo-600" />
                        </div>
                    </div>
                </div>
            </div>

            <Card padding="none">
                {isLoading ? (
                    <div className="p-6">
                        <table className="w-full">
                            <tbody>
                                {[...Array(pageSize)].map((_, i) => (
                                    <TableRowSkeleton key={i} cols={6} />
                                ))}
                            </tbody>
                        </table>
                    </div>
                ) : (
                    <OrderDataGrid
                        autoHeight
                        rows={orders}
                        page={page}
                        pageSize={pageSize}
                        rowCount={meta?.total_count ?? 0}
                        loading={isLoading}
                        onPageChange={setPage}
                        onPageSizeChange={handlePageSizeChange}
                        onView={viewOrder}
                    />
                )}
            </Card>

            <Modal
                isOpen={isDetailsOpen}
                onClose={closeDetails}
                title={`Order Details: ${openedRow?.order_number ?? ""}`}
                size="lg"
            >
                {selectedOrder ? (
                    <OrderDetailsModal
                        order={selectedOrder}
                        onUpdateStatus={handleUpdateStatus}
                        onChanged={reloadSelectedOrder}
                        isLoading={updateMutation.isPending}
                    />
                ) : (
                    <div className="flex justify-center py-12">
                        <Spinner size="lg" label="Loading order" />
                    </div>
                )}
            </Modal>

            <AddOrderModal
                isOpen={isAddOpen}
                onClose={() => setIsAddOpen(false)}
                isLoading={createMutation.isPending}
                onSave={async (payload, customerName) => {
                    try {
                        const order = await createMutation.mutateAsync(payload);
                        toast.success(
                            order?.payment_method === "cash_on_delivery"
                                ? `Order ${order.order_number} created and confirmed: cash on delivery.`
                                : `Order ${order?.order_number ?? ""} created. ${customerName} has been emailed a link to pay.`,
                        );
                        setIsAddOpen(false);
                        setPage(1);
                    } catch (error: unknown) {
                        toast.error((error as { message?: string })?.message || "The order couldn't be created.");
                    }
                }}
            />
        </div>
    );
}
