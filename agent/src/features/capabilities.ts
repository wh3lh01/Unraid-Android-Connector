import type { FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import { pingDocker, type DockerTransport } from '../adapters/docker.ts';
import { readArrayState, readDisks } from '../adapters/emhttp.ts';
import { LibvirtUnavailableError, listVms, type Virsh } from '../adapters/libvirt.ts';
import { InvalidSourceError, type FileSource } from '../adapters/file-source.ts';
import { probeNotifications } from './notifications.ts';
import {
  readCpuInfo,
  readCpuTimes,
  readLoadAverage,
  readMemoryInfo,
  readNetworkCounters,
  readUptimeSeconds,
} from '../adapters/proc.ts';
import { ERROR_RESPONSES } from '../core/http.ts';
import { AGENT_VERSION, API_VERSION } from '../version.ts';

const Feature = Type.Object({
  id: Type.String(),
  available: Type.Boolean(),
  reason: Type.Optional(Type.Enum(['missing', 'unreadable', 'invalid'], { type: 'string' })),
});

const Capabilities = Type.Object({
  apiVersion: Type.String(),
  agentVersion: Type.String(),
  features: Type.Array(Feature),
});

type Feature = Static<typeof Feature>;
type Capabilities = Static<typeof Capabilities>;

export interface CapabilitySources {
  readonly source: FileSource;
  readonly docker: DockerTransport;
  readonly virsh: Virsh;
}

/** A feature is available when its sources can be read and parsed right now. */
const PROBES: Readonly<Record<string, (sources: CapabilitySources) => Promise<unknown>>> = {
  system: ({ source }) =>
    Promise.all([
      readLoadAverage(source),
      readMemoryInfo(source),
      readCpuTimes(source),
      readUptimeSeconds(source),
      readNetworkCounters(source),
    ]),
  array: ({ source }) => readArrayState(source),
  disks: ({ source }) => readDisks(source),
  docker: ({ docker }) => pingDocker(docker),
  vms: ({ virsh }) => listVms(virsh),
  hardware: ({ source }) => readCpuInfo(source),
  notifications: ({ source }) => probeNotifications(source),
};

function reasonFor(error: unknown): NonNullable<Feature['reason']> {
  if (error instanceof InvalidSourceError) return 'invalid';
  if (error instanceof LibvirtUnavailableError) return 'missing';
  return (error as { code?: unknown } | null)?.code === 'ENOENT' ? 'missing' : 'unreadable';
}

export async function getCapabilities(sources: CapabilitySources): Promise<Capabilities> {
  const features = await Promise.all(
    Object.entries(PROBES).map(async ([id, probe]): Promise<Feature> => {
      try {
        await probe(sources);
        return { id, available: true };
      } catch (error) {
        return { id, available: false, reason: reasonFor(error) };
      }
    }),
  );
  return { apiVersion: API_VERSION, agentVersion: AGENT_VERSION, features };
}

export function registerCapabilities(app: FastifyInstance, sources: CapabilitySources): void {
  app.get(
    '/v1/capabilities',
    {
      schema: {
        operationId: 'getCapabilities',
        summary: 'What this agent can serve on this machine',
        security: [{ device: [] }],
        response: {
          200: { description: 'Agent capabilities', ...Capabilities },
          ...ERROR_RESPONSES,
        },
      },
    },
    () => getCapabilities(sources),
  );
}
