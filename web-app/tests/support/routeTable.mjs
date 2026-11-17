// Helpers for tests that check the app's route table (src/routes.ts).
import path from 'node:path';
import fs from 'node:fs';

export const STOREFRONT_LAYOUT = 'routes/layouts/storefront.tsx';
export const CLIENT_ONLY_LAYOUT = 'routes/layouts/client-only.tsx';

export async function loadRoutes() {
  const { default: routes } = await import(path.resolve('src/routes.ts'));
  return routes;
}

/** Every route with the files of the layouts it is nested in, outermost first. */
export function flattenRoutes(routes, ancestors = []) {
  return routes.flatMap((route) => [
    { ...route, ancestors },
    ...flattenRoutes(route.children ?? [], [...ancestors, route.file]),
  ]);
}

export async function findRoute(predicate) {
  return flattenRoutes(await loadRoutes()).find(predicate);
}

export const readSource = (relativePath) => fs.readFileSync(path.resolve('src', relativePath), 'utf-8');
