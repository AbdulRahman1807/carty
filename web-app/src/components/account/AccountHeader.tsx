import type { User } from '../../types';

/** The account page's banner: the customer's initial, "My Account" and their email. */
export default function AccountHeader({ user }: { user: Pick<User, 'name' | 'email'> }) {
  return (
    <div className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white shadow-md">
      <div className="absolute -top-16 -right-16 w-80 h-80 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
      <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
      <div className="relative max-w-[1400px] mx-auto px-6 lg:px-8 py-10 sm:py-14">
        <div className="flex items-center gap-4 sm:gap-6">
          <div className="w-14 h-14 sm:w-20 sm:h-20 bg-white/10 backdrop-blur-md border border-white/10 rounded-2xl sm:rounded-3xl flex items-center justify-center text-2xl sm:text-4xl font-display font-bold text-white shadow-inner">
            {user.name?.charAt(0)?.toUpperCase() || 'U'}
          </div>
          <div>
            <h1 className="text-3xl sm:text-5xl font-display font-bold tracking-tight text-white mb-1">
              My Account
            </h1>
            <p className="text-primary-100/80 text-sm sm:text-lg font-medium">{user.email}</p>
          </div>
        </div>
      </div>
    </div>
  );
}
