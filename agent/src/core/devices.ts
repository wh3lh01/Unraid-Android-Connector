import { createHash, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { join } from 'node:path';

import { createQueue, readIfExists, writeFileAtomic } from './files.ts';

export type Role = 'viewer' | 'operator';

export interface Device {
  readonly id: string;
  readonly name: string;
  readonly role: Role;
  readonly createdAt: string;
}

interface StoredDevice extends Device {
  readonly tokenHash: string;
}

export interface DeviceRegistry {
  list(): readonly Device[];
  isActive(id: string): boolean;
  /** The token is returned once; only its hash is kept. */
  add(name: string, role: Role): Promise<{ device: Device; token: string }>;
  authenticate(token: string): Device | null;
  /** Access ends before this returns a promise; the promise covers the disk. */
  revoke(id: string): Promise<boolean>;
  onRevoked(listener: (id: string) => void): void;
}

/** Tokens and codes are high-entropy random values, so a plain hash is enough. */
export function hashSecret(secret: string): string {
  return createHash('sha256').update(secret).digest('hex');
}

export function matchesHash(secret: string, hash: string): boolean {
  return timingSafeEqual(Buffer.from(hashSecret(secret), 'hex'), Buffer.from(hash, 'hex'));
}

function isStoredDevice(value: unknown): value is StoredDevice {
  const device = value as Partial<Record<keyof StoredDevice, unknown>> | null;
  return (
    typeof device?.id === 'string' &&
    typeof device.name === 'string' &&
    (device.role === 'viewer' || device.role === 'operator') &&
    typeof device.createdAt === 'string' &&
    typeof device.tokenHash === 'string' &&
    /^[0-9a-f]{64}$/.test(device.tokenHash)
  );
}

function withoutHash({ id, name, role, createdAt }: StoredDevice): Device {
  return { id, name, role, createdAt };
}

export async function loadDevices(stateDir: string): Promise<DeviceRegistry> {
  const path = join(stateDir, 'devices.json');
  const text = await readIfExists(path);
  const stored: unknown = text === null ? [] : JSON.parse(text);
  if (!Array.isArray(stored) || !stored.every(isStoredDevice)) {
    throw new Error(`Invalid ${path}`);
  }

  const devices = new Map(stored.map((device) => [device.id, device]));
  const listeners: ((id: string) => void)[] = [];
  const enqueue = createQueue();

  return {
    list: () => [...devices.values()].map(withoutHash),
    isActive: (id) => devices.has(id),

    add: (name, role) =>
      enqueue(async () => {
        const id = randomUUID();
        const secret = randomBytes(32).toString('base64url');
        const device = { id, name, role, createdAt: new Date().toISOString() };
        const entry = { ...device, tokenHash: hashSecret(secret) };
        await writeFileAtomic(path, JSON.stringify([...devices.values(), entry], null, 2));
        devices.set(id, entry);
        return { device, token: `${id}.${secret}` };
      }),

    authenticate(token) {
      const separator = token.indexOf('.');
      const entry = devices.get(token.slice(0, Math.max(separator, 0)));
      if (!entry || !matchesHash(token.slice(separator + 1), entry.tokenHash)) return null;
      return withoutHash(entry);
    },

    async revoke(id) {
      if (!devices.delete(id)) return false;
      for (const listener of listeners) listener(id);
      await enqueue(() =>
        writeFileAtomic(path, JSON.stringify([...devices.values()], null, 2)),
      );
      return true;
    },

    onRevoked: (listener) => void listeners.push(listener),
  };
}
