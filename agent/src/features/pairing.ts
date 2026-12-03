import type { FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import type { DeviceRegistry } from '../core/devices.ts';
import { ERROR_RESPONSES, HttpError } from '../core/http.ts';
import type { Pairing } from '../core/pairing.ts';

const PairBody = Type.Object({
  // No control characters: the name is shown in terminals and logs.
  deviceName: Type.String({
    minLength: 1,
    maxLength: 64,
    pattern: '^[^\\u0000-\\u001f\\u007f-\\u009f]+$',
  }),
});

const PairResult = Type.Object({
  deviceId: Type.String(),
  role: Type.Enum(['viewer', 'operator'], { type: 'string' }),
  token: Type.String(),
});

export function registerPairing(
  app: FastifyInstance,
  { devices, pairing }: { devices: DeviceRegistry; pairing: Pairing },
): void {
  app.post<{ Body: Static<typeof PairBody> }>(
    '/v1/pair',
    {
      config: { access: 'pairing' },
      schema: {
        operationId: 'pair',
        summary: 'Exchange a pairing code for a device token',
        security: [{ pairing: [] }],
        body: PairBody,
        response: {
          201: { description: 'Device paired; the token is shown only here', ...PairResult },
          401: ERROR_RESPONSES[401],
          429: ERROR_RESPONSES[429],
        },
      },
    },
    async (request, reply) => {
      const role = pairing.consume(request.pairingCode ?? '');
      if (!role) throw new HttpError(401, 'Not authorised');
      const { device, token } = await devices.add(request.body.deviceName, role);
      return reply.code(201).send({ deviceId: device.id, role, token });
    },
  );
}
