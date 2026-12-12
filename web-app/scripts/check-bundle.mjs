#!/usr/bin/env node
// Checks the production build (run after `npm run build`): what each storefront page makes a
// shopper download, read from React Router's client manifest (the files the browser loads for
// a route: its module, its parents' and their imports).
//
// - Storefront pages never load admin code: no admin page module, and not the admin's data
//   table (MUI DataGrid, about 190 KB compressed).
// - Each storefront page stays within a JavaScript budget (gzip), so a heavy import can't slip
//   into every shopper's page load unnoticed.
//
// Exits non-zero, listing what broke, when a rule fails.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const CLIENT_DIR = path.resolve('build/client');
const STOREFRONT_LAYOUT = 'routes/layouts/storefront';
const ADMIN_LAYOUT = 'routes/layouts/admin';
// Chunks named after admin-only libraries (Rollup names a chunk after its main module).
const ADMIN_ONLY_CHUNKS = [/\/DataGrid-[\w-]+\.js$/];
const STOREFRONT_BUDGET_KB = 232; // about 5% above the heaviest page (the account page) today; React 19 added ~22 KB to every page

function readManifest() {
  const assets = path.join(CLIENT_DIR, 'assets');
  if (!fs.existsSync(assets)) throw new Error('No build found: run `npm run build` first.');
  const file = fs.readdirSync(assets).find((name) => /^manifest-[\w-]+\.js$/.test(name));
  if (!file) throw new Error('No React Router client manifest in build/client/assets.');
  const source = fs.readFileSync(path.join(assets, file), 'utf8');
  return JSON.parse(source.slice(source.indexOf('{'), source.lastIndexOf('}') + 1));
}

const manifest = readManifest();
const routes = manifest.routes;

const ancestry = (id) => {
  const chain = [];
  for (let route = routes[id]; route; route = routes[route.parentId]) chain.unshift(route.id);
  return chain;
};

const filesFor = (id) => {
  const files = new Set([manifest.entry.module, ...manifest.entry.imports]);
  for (const routeId of ancestry(id)) {
    const route = routes[routeId];
    files.add(route.module);
    (route.imports ?? []).forEach((f) => files.add(f));
  }
  return files;
};

const gzipKb = (file) => zlib.gzipSync(fs.readFileSync(path.join(CLIENT_DIR, file))).length / 1024;

const pagesUnder = (layout) =>
  Object.values(routes).filter((r) => r.id !== layout && ancestry(r.id).includes(layout) && !r.id.startsWith('routes/layouts/'));

const storefrontPages = pagesUnder(STOREFRONT_LAYOUT);
const adminModules = new Set(pagesUnder(ADMIN_LAYOUT).map((r) => r.module).concat(routes[ADMIN_LAYOUT]?.module ?? []));

if (storefrontPages.length === 0 || adminModules.size === 0) {
  throw new Error('Could not find the storefront and admin routes in the manifest; has src/routes.ts changed?');
}

const problems = [];
const rows = [];
for (const page of storefrontPages) {
  const files = filesFor(page.id);
  const admin = [...files].filter((f) => adminModules.has(f) || ADMIN_ONLY_CHUNKS.some((re) => re.test(f)));
  if (admin.length) problems.push(`${page.id} loads admin code: ${admin.join(', ')}`);

  const kb = [...files].reduce((sum, f) => sum + gzipKb(f), 0);
  if (kb > STOREFRONT_BUDGET_KB) problems.push(`${page.id} loads ${kb.toFixed(0)} KB of JavaScript (gzip), over the ${STOREFRONT_BUDGET_KB} KB budget`);
  rows.push([page.id, kb]);
}

rows.sort((a, b) => b[1] - a[1]);
console.log(`Storefront pages, JavaScript loaded (gzip), budget ${STOREFRONT_BUDGET_KB} KB:`);
for (const [id, kb] of rows) console.log(`  ${kb.toFixed(0).padStart(4)} KB  ${id}`);

if (problems.length) {
  console.error('\nBundle check failed:');
  problems.forEach((p) => console.error(`  - ${p}`));
  process.exit(1);
}
console.log('\nBundle check passed: no storefront page loads admin code.');
