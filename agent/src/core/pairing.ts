import { randomBytes } from 'node:crypto';

import { hashSecret, matchesHash, type Role } from './devices.ts';

export const PAIRING_TTL_MS = 5 * 60 * 1000;

export interface Pairing {
  /** Replaces any code still open, so at most one is valid. */
  open(role: Role): { code: string; expiresAt: string };
  isValid(code: string): boolean;
  /** Returns the role and closes the code, or null if it is not valid. */
  consume(code: string): Role | null;
}

export function createPairing(now: () => number = Date.now): Pairing {
  let current: { hash: string; role: Role; expiresAt: number } | null = null;

  const match = (code: string) =>
    current && now() < current.expiresAt && matchesHash(code, current.hash) ? current : null;

  return {
    open(role) {
      const code = randomBytes(16).toString('base64url');
      const expiresAt = now() + PAIRING_TTL_MS;
      current = { hash: hashSecret(code), role, expiresAt };
      return { code, expiresAt: new Date(expiresAt).toISOString() };
    },
    isValid: (code) => match(code) !== null,
    consume(code) {
      const role = match(code)?.role ?? null;
      if (role) current = null;
      return role;
    },
  };
}

/** What the QR code carries. */
export function pairingUri(url: string, code: string, fingerprint: string): string {
  return `unraid-agent://pair?${new URLSearchParams({ url, code, fp: fingerprint })}`;
}
