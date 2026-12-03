import type { FastifyInstance, FastifyRequest } from 'fastify';

import type { Audit } from './audit.ts';
import type { Device, DeviceRegistry } from './devices.ts';
import { HttpError } from './http.ts';
import type { Pairing } from './pairing.ts';
import { createRateLimit } from './rate-limit.ts';

/** `pairing` routes take a pairing code; the others a token of at least that role. */
type Access = 'pairing' | 'viewer' | 'operator';

declare module 'fastify' {
  interface FastifyContextConfig {
    /** Defaults to `viewer` for reads and `operator` for everything else. */
    access?: Access;
  }
  interface FastifyRequest {
    device: Device | null;
    pairingCode: string | null;
    finishAudit: ((outcome: string) => Promise<void>) | null;
  }
}

const REQUESTS_PER_MINUTE = 300;
const FAILURES_PER_MINUTE = 10;

function accessOf(request: FastifyRequest): Access {
  const isRead = request.method === 'GET' || request.method === 'HEAD';
  return request.routeOptions.config.access ?? (isRead ? 'viewer' : 'operator');
}

function credentials(request: FastifyRequest, scheme: string): string {
  const [given, value] = (request.headers.authorization ?? '').split(' ');
  return given?.toLowerCase() === scheme && value ? value : '';
}

/**
 * Authenticates and authorises in `onRequest`, before any body is read, then
 * audits every operation that is not a read.
 */
export function registerAuth(
  app: FastifyInstance,
  { devices, pairing, audit }: { devices: DeviceRegistry; pairing: Pairing; audit: Audit },
): void {
  const requests = createRateLimit(REQUESTS_PER_MINUTE);
  const failures = createRateLimit(FAILURES_PER_MINUTE);

  app.decorateRequest('device', null);
  app.decorateRequest('pairingCode', null);
  app.decorateRequest('finishAudit', null);

  app.addHook('onRequest', async (request, reply) => {
    const access = accessOf(request);
    if (requests.isExceeded(request.ip) || failures.isExceeded(request.ip)) {
      throw new HttpError(429, 'Too many requests');
    }
    requests.hit(request.ip);

    if (access === 'pairing') {
      const code = credentials(request, 'pairing');
      if (pairing.isValid(code)) {
        request.pairingCode = code;
        return;
      }
    } else {
      request.device = devices.authenticate(credentials(request, 'bearer'));
      if (request.device) {
        if (access === 'operator' && request.device.role !== 'operator') {
          throw new HttpError(403, 'This device can only view');
        }
        return;
      }
    }
    failures.hit(request.ip);
    reply.header('www-authenticate', access === 'pairing' ? 'Pairing' : 'Bearer');
    throw new HttpError(401, 'Not authorised');
  });

  app.addHook('preHandler', async (request) => {
    const { device } = request;
    // The device may have been revoked while its body was still arriving.
    if (device && !devices.isActive(device.id)) throw new HttpError(401, 'Not authorised');
    if (accessOf(request) === 'viewer' || request.is404) return;
    request.finishAudit = await audit.start(
      device ? `device:${device.id}` : `pairing:${request.ip}`,
      `${request.method} ${request.url}`,
    );
  });

  app.addHook('onResponse', async (request, reply) => {
    await request
      .finishAudit?.(String(reply.statusCode))
      .catch((error: unknown) => console.error('Audit failed:', error));
  });
}
