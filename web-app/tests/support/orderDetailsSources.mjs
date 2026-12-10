// The admin order view is OrderDetailsModal plus the rules and sections it is made of. The guard
// tests that read source text read all of it, so moving code between these files can't make a
// guard pass by no longer looking at the code it guards.
import fs from 'node:fs';
import path from 'node:path';

const PARTS = [
  'src/components/orders/OrderDetailsModal.tsx',
  'src/lib/adminOrder.ts',
];
const COMPONENTS = 'src/components/orders/orderDetails';

export const orderDetailsFiles = () => [
  ...PARTS,
  ...(fs.existsSync(COMPONENTS) ? fs.readdirSync(COMPONENTS).filter((name) => /\.tsx?$/.test(name)).map((name) => `${COMPONENTS}/${name}`) : []),
];

const read = (file) => fs.readFileSync(path.resolve(file), 'utf-8');

/** Every admin order view file's text, one string. */
export const orderDetailsSource = () => orderDetailsFiles().map(read).join('\n');
