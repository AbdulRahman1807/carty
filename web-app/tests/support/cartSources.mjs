// The cart page is the page plus the rules, hook and components it is made of. The guard tests that
// read source text read all of it, so moving code between these files can't make a guard pass by no
// longer looking at the code it guards.
import fs from 'node:fs';
import path from 'node:path';

const PARTS = [
  'src/pages/Cart.tsx',
  'src/lib/cart.ts',
  'src/hooks/useCartActions.ts',
];
const COMPONENTS = 'src/components/cart';

export const cartFiles = () => [
  ...PARTS,
  ...(fs.existsSync(COMPONENTS) ? fs.readdirSync(COMPONENTS).filter((name) => /\.tsx?$/.test(name)).map((name) => `${COMPONENTS}/${name}`) : []),
];

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

/** Every cart page file's text, one string. */
export const cartSource = () => cartFiles().map(read).join('\n');
