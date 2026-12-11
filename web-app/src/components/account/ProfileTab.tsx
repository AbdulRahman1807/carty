import { Check, Mail, Pencil, User as UserIcon, X } from 'lucide-react';
import type { useProfileEdit } from '../../hooks/useProfileEdit';
import type { User } from '../../types';
import ChangePasswordForm from '../auth/ChangePasswordForm';
import DeleteAccount from './DeleteAccount';
import Input from '../ui/Input';

/** The Profile tab: the customer's details (the name can be edited) and the password form. */
export default function ProfileTab({ user, edit }: { user: User; edit: ReturnType<typeof useProfileEdit> }) {
  return (
    <>
      <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
        <div className="px-6 sm:px-8 py-8 border-b border-neutral-100 bg-neutral-50/50 flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <h2 className="text-2xl font-display font-bold text-neutral-900">Personal Information</h2>
            <p className="text-sm text-neutral-500 mt-1">
              Manage your account details and profile information.
            </p>
          </div>
          <div className="flex items-center gap-3">
            {edit.isEditing ? (
              <>
                <button
                  type="button"
                  onClick={edit.cancel}
                  disabled={edit.isSaving}
                  className="inline-flex items-center justify-center gap-2 rounded-xl border border-neutral-200 bg-white px-4 py-2.5 text-sm font-bold text-neutral-700 transition-colors hover:bg-neutral-50 disabled:cursor-not-allowed disabled:opacity-60"
                >
                  <X className="w-4 h-4" />
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={edit.save}
                  disabled={edit.isSaving}
                  className="inline-flex items-center justify-center gap-2 rounded-xl bg-gradient-to-r from-primary-600 to-accent-600 px-4 py-2.5 text-sm font-bold text-white shadow-md transition-all hover:from-primary-500 hover:to-accent-500 disabled:cursor-not-allowed disabled:opacity-60"
                >
                  <Check className="w-4 h-4" />
                  {edit.isSaving ? 'Saving...' : 'Save changes'}
                </button>
              </>
            ) : (
              <button
                type="button"
                onClick={edit.startEditing}
                className="inline-flex items-center justify-center gap-2 rounded-xl border border-primary-200 bg-white px-4 py-2.5 text-sm font-bold text-primary-700 transition-colors hover:bg-primary-50"
              >
                <Pencil className="w-4 h-4" />
                Edit profile
              </button>
            )}
          </div>
        </div>

        <div className="px-6 sm:px-8 py-8 grid grid-cols-1 md:grid-cols-2 gap-6">
          <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
            <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1 flex items-center gap-2">
              <UserIcon className="w-4 h-4" /> Full Name
            </p>
            {edit.isEditing ? (
              <Input
                value={edit.name}
                onChange={(e) => edit.changeName(e.target.value)}
                error={edit.error}
                placeholder="Enter your full name"
                leftIcon={<UserIcon className="w-4 h-4" />}
                className="mt-2 h-12 rounded-xl border-neutral-200 bg-neutral-50/60 font-medium text-neutral-900"
              />
            ) : (
              <p className="text-lg font-bold text-neutral-900">{user.name || 'Not provided'}</p>
            )}
          </div>
          <div className={`rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 transition-colors ${edit.isEditing ? 'opacity-80 bg-neutral-50/50' : 'hover:border-primary-200'}`}>
            <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">
              Email Address {edit.isEditing && <span className="text-neutral-400 capitalize normal-case text-[10px] ml-1">(Read-only)</span>}
            </p>
            <p className="text-lg font-bold text-neutral-900 flex items-center gap-2">
              <Mail className="w-4 h-4 text-neutral-400" />
              {user.email || 'Not provided'}
            </p>
          </div>
          <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
            <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">Phone Number</p>
            <p className="text-lg font-bold text-neutral-900">{user.phone || 'Not provided'}</p>
          </div>
          <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
            <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">Account Role</p>
            <p className="text-lg font-bold text-neutral-900 capitalize">{user.role}</p>
          </div>
          <div className="rounded-2xl border border-neutral-100 bg-neutral-900 px-6 py-5 md:col-span-2">
            <p className="text-xs font-bold uppercase tracking-widest text-neutral-400 mb-1">Member Since</p>
            <p className="text-xl font-display font-bold text-white">
              {new Date(user.createdAt).toLocaleDateString("en-IN", {
                day: "numeric",
                month: "long",
                year: "numeric",
              })}
            </p>
          </div>
        </div>
      </div>

      <div className="mt-6 bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 px-6 sm:px-8 py-8 animate-fade-in">
        <h2 className="text-2xl font-display font-bold text-neutral-900">Password</h2>
        <p className="text-sm text-neutral-500 mt-1 mb-6">
          Change your password. You'll stay signed in here and be signed out everywhere else.
        </p>
        <ChangePasswordForm user={user} />
      </div>

      <DeleteAccount />
    </>
  );
}
