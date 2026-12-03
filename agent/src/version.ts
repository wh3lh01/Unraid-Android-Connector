import { readFileSync } from 'node:fs';

const manifest = JSON.parse(
  readFileSync(new URL('../package.json', import.meta.url), 'utf8'),
) as { version: string };

export const AGENT_VERSION = manifest.version;

/** Changes only on a breaking contract change; matches the `/v1` path. */
export const API_VERSION = '1';
