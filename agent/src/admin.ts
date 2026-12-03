import { chmod, mkdir, rm } from 'node:fs/promises';
import { dirname } from 'node:path';
import Fastify, { type FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import type { Audit } from './core/audit.ts';
import type { DeviceRegistry } from './core/devices.ts';
import { handleErrors, HttpError } from './core/http.ts';
import { pairingUri, type Pairing } from './core/pairing.ts';

const OpenPairing = Type.Object({
  role: Type.Enum(['viewer', 'operator'], { type: 'string' }),
  host: Type.String({ pattern: '^([A-Za-z0-9.-]{1,253}|\\[[0-9A-Fa-f:]{2,45}\\])$' }),
});

export interface AdminDeps {
  readonly devices: DeviceRegistry;
  readonly pairing: Pairing;
  readonly audit: Audit;
  readonly fingerprint: string;
  readonly port: number;
}

/**
 * Local administration for the command line and the plugin page. It has no
 * login: whoever can open the socket (root only) is the administrator.
 */
export function buildAdmin({ devices, pairing, audit, fingerprint, port }: AdminDeps) {
  const app: FastifyInstance = Fastify();
  handleErrors(app);

  app.post<{ Body: Static<typeof OpenPairing> }>(
    '/pairing',
    { schema: { body: OpenPairing } },
    ({ body: { role, host } }) =>
      audit.run('local', `pairing.open ${role}`, async () => {
        const { code, expiresAt } = pairing.open(role);
        return { uri: pairingUri(`https://${host}:${port}`, code, fingerprint), expiresAt };
      }),
  );

  app.get('/devices', async () => devices.list());

  app.delete<{ Params: { id: string } }>('/devices/:id', async ({ params: { id } }, reply) => {
    if (!devices.isActive(id)) throw new HttpError(404, 'No such device');
    // Cutting access never waits for the log, unlike every other action.
    const revoked = devices.revoke(id);
    const [audited] = await Promise.allSettled([
      audit.run('local', `device.revoke ${id}`, () => revoked),
      revoked,
    ]);
    if (audited.status === 'rejected') throw audited.reason;
    return reply.code(204).send();
  });

  return app;
}

export async function listenAdmin(app: FastifyInstance, path: string): Promise<void> {
  const isPipe = path.startsWith('\\\\.\\pipe\\'); // Windows, development only
  if (!isPipe) {
    // A directory of our own is closed from the start. One that already exists is
    // left as it is: it may be shared, like /tmp.
    await mkdir(dirname(path), { recursive: true, mode: 0o700 });
    await rm(path, { force: true });
  }
  await app.listen({ path });
  if (!isPipe) await chmod(path, 0o600);
}
