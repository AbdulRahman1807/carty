import { execSync } from 'node:child_process';

// Locally the API runs in a `docker compose run` container, which outlives the CLI that Playwright
// stops. Remove it so the next run can bind the port.
export default function globalTeardown() {
  if (process.env.CI) return;
  execSync('docker rm -f carty-e2e-backend', { stdio: 'ignore' });
}
