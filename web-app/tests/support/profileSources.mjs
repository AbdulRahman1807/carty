// The account page is the page plus the rules, hooks and components it is made of. The guard tests
// that read source text read all of it, so moving code between these files can't make a guard pass
// by no longer looking at the code it guards.
import fs from 'node:fs';
import path from 'node:path';

const PARTS = [
  'src/pages/Profile.tsx',
  'src/lib/account.ts',
  'src/lib/customerOrders.ts',
  'src/hooks/useAccountTab.ts',
  'src/hooks/useProfileEdit.ts',
  'src/hooks/useCustomerOrders.ts',
  'src/hooks/useCancelOrder.ts',
  'src/hooks/useBuyAgain.ts',
  'src/hooks/useResumePayment.ts',
  'src/hooks/useWishlistProducts.ts',
  'src/hooks/useAddressBook.ts',
];
const COMPONENTS = 'src/components/account';

export const profileFiles = () => [
  ...PARTS,
  ...(fs.existsSync(COMPONENTS) ? fs.readdirSync(COMPONENTS).filter((name) => /\.tsx?$/.test(name)).map((name) => `${COMPONENTS}/${name}`) : []),
];

export const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

/** Every account file's text, one string. */
export const profileSource = () => profileFiles().map(read).join('\n');
