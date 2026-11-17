import { useCallback, useEffect, useState } from 'react';
import { MailPlus, RefreshCw, UserMinus, Users } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import ConfirmDialog from '../ui/ConfirmDialog';
import { teamApi, TeamMember, TeamRole } from '../../api/team';
import { apiErrorMessage } from '../../utils/apiError';
import { ROLE_LABELS } from '../../utils/roles';

const ROLE_HELP: Record<TeamRole, string> = {
  owner: 'Everything, including settings, payments, refunds by hand, payment reviews, the team and the activity log.',
  staff: 'Products, categories, collections, the online store (homepage, banners, announcements), orders, shipping, cancellations, returns and reviews. Cancellations and returns refund customers automatically.',
};

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type PendingAction =
  | { kind: 'role'; member: TeamMember; role: TeamRole }
  | { kind: 'remove'; member: TeamMember };

const displayName = (member: TeamMember) => member.name || member.email_address;

/**
 * Settings › Team (owners only). Owners invite people by email; each person sets their own
 * password from the link. The store always keeps at least one owner (the API enforces it).
 */
export default function TeamSettings() {
  const [members, setMembers] = useState<TeamMember[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<number | null>(null);
  const [pending, setPending] = useState<PendingAction | null>(null);

  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [role, setRole] = useState<TeamRole>('staff');
  const [emailError, setEmailError] = useState<string | undefined>();
  const [inviting, setInviting] = useState(false);

  const load = useCallback(async () => {
    try {
      setMembers(await teamApi.list());
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't load your team"));
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const handleInvite = async (e: React.FormEvent) => {
    e.preventDefault();
    const address = email.trim();
    if (!EMAIL_PATTERN.test(address)) {
      setEmailError('Enter a valid email address');
      return;
    }
    setInviting(true);
    try {
      const res = await teamApi.invite({ email_address: address, name: name.trim() || undefined, role });
      toast.success(res.message || `Invitation sent to ${address}`);
      setEmail('');
      setName('');
      setRole('staff');
      await load();
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't send the invitation"));
    } finally {
      setInviting(false);
    }
  };

  const handleResend = async (member: TeamMember) => {
    setBusyId(member.id);
    try {
      const res = await teamApi.resendInvitation(member.id);
      toast.success(res.message || `Invitation sent again to ${member.email_address}`);
      await load();
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't resend the invitation"));
    } finally {
      setBusyId(null);
    }
  };

  const confirmPending = async () => {
    if (!pending) return;
    const { member } = pending;
    setBusyId(member.id);
    try {
      const res = pending.kind === 'role'
        ? await teamApi.changeRole(member.id, pending.role)
        : await teamApi.remove(member.id);
      toast.success(res.message || 'Team updated');
      setPending(null);
      await load();
    } catch (error) {
      toast.error(apiErrorMessage(error, "Couldn't update the team"));
    } finally {
      setBusyId(null);
    }
  };

  const ownerCount = members.filter((m) => m.role === 'owner').length;

  return (
    <div className="space-y-6">
      {/* ── Invite ── */}
      <form onSubmit={handleInvite} className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-5">
        <div>
          <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2">
            <MailPlus className="w-5 h-5 text-primary-600" />
            Invite someone
          </h2>
          <p className="text-sm text-neutral-500 mt-1">
            They'll get an email with a link to set their own password. The link works for 7 days.
          </p>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <Input
            label="Email address"
            type="email"
            required
            value={email}
            error={emailError}
            onChange={(e) => {
              setEmail(e.target.value);
              setEmailError(undefined);
            }}
            placeholder="name@example.com"
          />
          <Input label="Name (optional)" value={name} onChange={(e) => setName(e.target.value)} placeholder="Asha Rao" />
          <div className="space-y-1.5">
            <label htmlFor="team-invite-role" className="block text-sm font-medium text-neutral-700">Role</label>
            <select
              id="team-invite-role"
              value={role}
              onChange={(e) => setRole(e.target.value as TeamRole)}
              className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm focus:border-primary-500 focus:ring-2 focus:ring-primary-500/20 outline-none"
            >
              <option value="staff">Staff</option>
              <option value="owner">Owner</option>
            </select>
          </div>
        </div>
        <p className="text-xs text-neutral-500">{ROLE_LABELS[role]}: {ROLE_HELP[role]}</p>

        <div className="flex justify-end">
          <Button type="submit" isLoading={inviting} disabled={inviting} leftIcon={<MailPlus className="w-4 h-4" />}>
            Send invitation
          </Button>
        </div>
      </form>

      {/* ── Members ── */}
      <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
        <div className="p-6 sm:px-8 border-b border-neutral-100">
          <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2">
            <Users className="w-5 h-5 text-primary-600" />
            Your team
          </h2>
          <p className="text-sm text-neutral-500 mt-1">
            Changing someone's role or removing them signs them out everywhere. Removed people keep their customer account.
          </p>
        </div>

        {loading ? (
          <p className="p-6 sm:px-8 text-sm text-neutral-500">Loading…</p>
        ) : (
          <ul className="divide-y divide-neutral-100">
            {members.map((member) => {
              const isLastOwner = member.role === 'owner' && ownerCount === 1;
              return (
                <li key={member.id} className="p-4 sm:px-8 flex flex-col md:flex-row md:items-center gap-4 justify-between">
                  <div className="flex items-center gap-3 min-w-0">
                    <div className="w-10 h-10 shrink-0 bg-gradient-to-br from-primary-600 to-accent-600 rounded-full flex items-center justify-center text-white font-semibold">
                      {displayName(member).charAt(0).toUpperCase()}
                    </div>
                    <div className="min-w-0">
                      <p className="font-semibold text-neutral-900 truncate">
                        {displayName(member)}
                        {member.is_current_user && <span className="ml-2 text-xs font-medium text-neutral-500">(you)</span>}
                      </p>
                      <p className="text-sm text-neutral-500 truncate">{member.email_address}</p>
                      {member.status === 'invited' && <p className="text-xs text-amber-700 mt-0.5">Invitation sent, not accepted yet</p>}
                      {member.status === 'invitation_expired' && <p className="text-xs text-red-600 mt-0.5">Invitation expired</p>}
                    </div>
                  </div>

                  <div className="flex flex-wrap items-center gap-2">
                    <label className="sr-only" htmlFor={`team-role-${member.id}`}>Role for {displayName(member)}</label>
                    <select
                      id={`team-role-${member.id}`}
                      value={member.role}
                      disabled={member.is_current_user || busyId === member.id || isLastOwner}
                      title={member.is_current_user ? 'Another owner can change your role' : isLastOwner ? 'The store must always have an owner' : undefined}
                      onChange={(e) => setPending({ kind: 'role', member, role: e.target.value as TeamRole })}
                      className="rounded-lg border border-neutral-300 bg-white px-3 py-2 text-sm disabled:bg-neutral-50 disabled:text-neutral-500"
                    >
                      <option value="owner">Owner</option>
                      <option value="staff">Staff</option>
                    </select>
                    {member.status !== 'active' && (
                      <Button
                        size="sm"
                        variant="outline"
                        onClick={() => handleResend(member)}
                        disabled={busyId === member.id}
                        leftIcon={<RefreshCw className="w-3.5 h-3.5" />}
                      >
                        Resend invite
                      </Button>
                    )}
                    {!member.is_current_user && !isLastOwner && (
                      <Button
                        size="sm"
                        variant="ghost"
                        onClick={() => setPending({ kind: 'remove', member })}
                        disabled={busyId === member.id}
                        leftIcon={<UserMinus className="w-3.5 h-3.5" />}
                        className="text-red-600 hover:bg-red-50"
                      >
                        Remove
                      </Button>
                    )}
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </div>

      <ConfirmDialog
        isOpen={!!pending}
        onClose={() => setPending(null)}
        onConfirm={confirmPending}
        isLoading={!!pending && busyId === pending.member.id}
        variant={pending?.kind === 'remove' || (pending?.kind === 'role' && pending.role === 'owner') ? 'danger' : 'warning'}
        title={pending?.kind === 'remove' ? 'Remove from team?' : `Make ${pending ? displayName(pending.member) : ''} ${pending?.kind === 'role' ? ROLE_LABELS[pending.role].toLowerCase() : ''}?`}
        message={
          !pending
            ? ''
            : pending.kind === 'remove'
              ? `${displayName(pending.member)} will lose access to the admin panel and be signed out. Their customer account and orders stay.`
              : `${ROLE_LABELS[pending.role]}: ${ROLE_HELP[pending.role]} They'll be signed out and need to sign in again.`
        }
        confirmText={pending?.kind === 'remove' ? 'Remove' : 'Change role'}
      />
    </div>
  );
}
