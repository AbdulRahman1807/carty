// The checkout is the page plus the rules, hooks and components it is made of. The guard tests that
// read source text read all of it, so moving code between these files can't make a guard pass by
// no longer looking at the code it guards.
import fs from 'node:fs';
import path from 'node:path';

const PARTS = [
  'src/pages/Checkout.tsx',
  'src/lib/checkout.ts',
  'src/hooks/useShippingForm.ts',
  'src/hooks/useOrderQuote.ts',
  'src/hooks/usePlaceOrder.ts',
];
const COMPONENTS = 'src/components/checkout';

export const checkoutFiles = () => [
  ...PARTS,
  ...(fs.existsSync(COMPONENTS) ? fs.readdirSync(COMPONENTS).filter((name) => /\.tsx?$/.test(name)).map((name) => `${COMPONENTS}/${name}`) : []),
];

export const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

/** Every checkout file's text, one string. */
export const checkoutSource = () => checkoutFiles().map(read).join('\n');
