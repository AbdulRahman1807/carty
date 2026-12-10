// The order confirmation is the page plus the rules, hook and components it is made of. The guard
// tests that read source text read all of it, so moving code between these files can't make a
// guard pass by no longer looking at the code it guards.
import fs from 'node:fs';
import path from 'node:path';

const PARTS = [
  'src/pages/OrderConfirmation.tsx',
  'src/lib/orderConfirmation.ts',
  'src/hooks/useOrderConfirmation.ts',
];
const COMPONENTS = 'src/components/orderConfirmation';

export const orderConfirmationFiles = () => [
  ...PARTS,
  ...(fs.existsSync(COMPONENTS) ? fs.readdirSync(COMPONENTS).filter((name) => /\.tsx?$/.test(name)).map((name) => `${COMPONENTS}/${name}`) : []),
];

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

/** Every order confirmation file's text, one string. */
export const orderConfirmationSource = () => orderConfirmationFiles().map(read).join('\n');
