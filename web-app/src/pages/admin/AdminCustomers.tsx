import { useState } from "react";
import { Link } from "react-router";
import { Users, UserCog } from "lucide-react";
import { toast } from "react-toastify/unstyled";

import Card from "../../components/ui/Card";
import Modal from "../../components/ui/Modal";
import ConfirmDialog from "../../components/ui/ConfirmDialog";
import { TableRowSkeleton } from "../../components/ui/Skeleton";

import { useUsers, useUpdateUser, useDeleteUser } from "../../hooks/useUsers";
import { useAuth } from "../../contexts/useAuth";
import { ROUTES } from "../../config/routes.constants";

import CustomerForm from "../../components/users/CustomerForm";
import CustomerDataGrid from "../../components/users/CustomerDataGrid";
import type { User, UserPayload } from "../../api/users";
import { apiErrorMessage } from "../../utils/apiError";

/**
 * Customer accounts. Accounts are created by customers themselves (sign-up or checkout); the
 * store team can correct a name or phone number, and only the owner can delete an account.
 * The team (owners and staff) is managed in Settings › Team.
 */
export default function AdminCustomers() {
  const { isOwner } = useAuth();
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(10);

  const { data, isLoading } = useUsers(page, pageSize, "customer");
  const customers = data?.data ?? [];
  const meta = data?.meta;

  const updateMutation = useUpdateUser();
  const deleteMutation = useDeleteUser();

  const [editing, setEditing] = useState<User | null>(null);
  const [deleting, setDeleting] = useState<User | null>(null);

  const handleUpdate = async (payload: UserPayload) => {
    if (!editing) return;
    try {
      await updateMutation.mutateAsync({ id: editing.id, payload });
      toast.success("Customer updated");
      setEditing(null);
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't update the customer"));
    }
  };

  const handleDelete = async () => {
    if (!deleting) return;
    try {
      await deleteMutation.mutateAsync(deleting.id);
      toast.success("Account deleted");
      setDeleting(null);
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't delete the account"));
    }
  };

  const handlePageSizeChange = (newPageSize: number) => {
    setPageSize(newPageSize);
    setPage(1);
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Customers</h1>
          <p className="text-sm text-neutral-500 mt-1">People with an account at your store</p>
        </div>

        {isOwner && (
          <Link
            to={`${ROUTES.ADMIN_SETTINGS}?tab=team`}
            className="inline-flex items-center justify-center gap-2 px-5 py-2.5 text-sm font-semibold text-neutral-700 bg-white border border-neutral-200 rounded-xl hover:bg-neutral-50 transition-colors"
          >
            <UserCog className="w-4 h-4" />
            Manage your team
          </Link>
        )}
      </div>

      {meta && (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="group relative bg-white rounded-2xl p-6 border border-neutral-100 transition-all duration-300 hover:shadow-xl hover:-translate-y-1 overflow-hidden">
            <div className="absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-accent-500 to-accent-400 opacity-80" />
            <div className="flex items-start justify-between">
              <div>
                <p className="text-sm font-medium text-neutral-500 mb-1">Customer accounts</p>
                <p className="text-3xl font-display font-bold text-neutral-900 tracking-tight">{meta.total_count}</p>
              </div>
              <div className="p-3 rounded-xl bg-accent-50 transition-transform duration-300 group-hover:scale-110">
                <Users className="w-6 h-6 text-accent-600" />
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
                {[...Array(pageSize)].map((_, i) => (
                  <TableRowSkeleton key={i} cols={4} />
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <CustomerDataGrid
            rows={customers}
            page={page}
            pageSize={pageSize}
            rowCount={meta?.total_count ?? 0}
            loading={isLoading}
            onPageChange={setPage}
            onPageSizeChange={handlePageSizeChange}
            onEdit={setEditing}
            onDelete={isOwner ? setDeleting : undefined}
          />
        )}
      </Card>

      <Modal isOpen={!!editing} onClose={() => setEditing(null)} title="Edit Customer">
        {editing && <CustomerForm customer={editing} isLoading={updateMutation.isPending} onSubmit={handleUpdate} />}
      </Modal>

      <ConfirmDialog
        isOpen={!!deleting}
        onClose={() => setDeleting(null)}
        onConfirm={handleDelete}
        title="Delete Account"
        message={`Delete ${deleting?.name || deleting?.email_address}'s account? Their name, contact details, addresses and reviews are removed and they can't sign in again. Their orders stay, without personal details, for your tax records. This can't be undone.`}
        confirmText="Delete"
        variant="danger"
        isLoading={deleteMutation.isPending}
      />
    </div>
  );
}
