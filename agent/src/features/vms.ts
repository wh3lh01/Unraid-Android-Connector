import type { FastifyInstance } from 'fastify';
import { Type, type TSchema } from 'typebox';

import { InvalidSourceError } from '../adapters/file-source.ts';
import {
  LibvirtRefusedError,
  LibvirtUnavailableError,
  listVms,
  runVmAction,
  sampleRunningVms,
  VM_ACTIONS,
  VM_UUID,
  type Virsh,
  type VmAction,
  type VmSample,
} from '../adapters/libvirt.ts';
import { ERROR_RESPONSES, HttpError } from '../core/http.ts';

const Nullable = <T extends TSchema>(schema: T) => Type.Union([schema, Type.Null()]);

export const VmInfo = Type.Object({
  uuid: Type.String(),
  name: Type.String(),
  state: Type.Enum(
    ['running', 'blocked', 'paused', 'shuttingDown', 'shutoff', 'crashed', 'suspended', 'unknown'],
    { type: 'string' },
  ),
  autostart: Type.Boolean(),
  vcpus: Nullable(Type.Integer()),
  memoryBytes: Nullable(Type.Integer()),
});

export const VmStats = Type.Object({
  uuid: Type.String(),
  /** Share of the VM's own vCPUs: 100 is all of them busy. Null until two readings. */
  cpuPercent: Nullable(Type.Number()),
  memoryBytes: Nullable(Type.Integer()),
});

export interface VmStats {
  uuid: string;
  cpuPercent: number | null;
  memoryBytes: number | null;
}

const error = (description: string) => ({ ...ERROR_RESPONSES[401], description });

export function toHttpError(cause: unknown): HttpError {
  if (cause instanceof HttpError) return cause;
  if (cause instanceof LibvirtRefusedError) return new HttpError(409, 'libvirt refused');
  console.error('VMs failed:', cause);
  if (cause instanceof LibvirtUnavailableError) return new HttpError(503, 'VMs are not running');
  if (cause instanceof InvalidSourceError) return new HttpError(502, 'libvirt failed');
  return new HttpError(503, 'VMs are not running');
}

async function libvirt<T>(task: () => Promise<T>): Promise<T> {
  try {
    return await task();
  } catch (cause) {
    throw toHttpError(cause);
  }
}

// ---------------------------------------------------------------------------

export interface VmStatsMonitor {
  sample(): Promise<VmStats[]>;
  /** Forgets the readings once nobody has asked for `idleMs`. */
  releaseIfIdle(idleMs?: number): void;
}

const MIN_INTERVAL_MS = 1000;
const IDLE_MS = 10 * 1000;

export function createVmStatsMonitor(virsh: Virsh, now: () => number = Date.now): VmStatsMonitor {
  let previous = new Map<string, { at: number; sample: VmSample }>();
  let last: { at: number; stats: VmStats[] } | null = null;
  let pending: Promise<VmStats[]> | null = null;

  async function measure(): Promise<VmStats[]> {
    const samples = await sampleRunningVms(virsh);
    const at = now();
    const next = new Map<string, { at: number; sample: VmSample }>();
    const stats = samples.map((sample): VmStats => {
      next.set(sample.uuid, { at, sample });
      const before = previous.get(sample.uuid);
      const seconds = before ? (at - before.at) / 1000 : 0;
      const used = before ? sample.cpuNs - before.sample.cpuNs : -1;
      return {
        uuid: sample.uuid,
        cpuPercent:
          seconds > 0 && used >= 0
            ? Math.round((used / (seconds * 1e9 * Math.max(1, sample.vcpus))) * 1000) / 10
            : null,
        memoryBytes: sample.memoryBytes,
      };
    });
    previous = next;
    last = { at, stats };
    return stats;
  }

  return {
    sample() {
      if (last && now() - last.at < MIN_INTERVAL_MS) return Promise.resolve(last.stats);
      pending ??= measure().finally(() => (pending = null));
      return pending;
    },
    releaseIfIdle(idleMs = IDLE_MS) {
      if (last && !pending && now() - last.at >= idleMs) {
        previous = new Map();
        last = null;
      }
    },
  };
}

// ---------------------------------------------------------------------------

export interface VmDeps {
  readonly virsh: Virsh;
  readonly vmStats: VmStatsMonitor;
}

export function registerVms(app: FastifyInstance, { virsh, vmStats }: VmDeps): void {
  const unavailable = {
    502: error('libvirt gave an unexpected answer'),
    503: error('The VM manager is not running'),
  };

  app.get(
    '/v1/vms',
    {
      schema: {
        operationId: 'getVms',
        summary: 'Every VM with state, vCPUs and memory; never its XML',
        security: [{ device: [] }],
        response: {
          200: { description: 'VMs', ...Type.Array(VmInfo) },
          ...unavailable,
          ...ERROR_RESPONSES,
        },
      },
    },
    () => libvirt(() => listVms(virsh)),
  );

  app.get(
    '/v1/vms/stats',
    {
      schema: {
        operationId: 'getVmStats',
        summary: 'CPU and memory of running VMs',
        security: [{ device: [] }],
        response: {
          200: { description: 'Stats', ...Type.Array(VmStats) },
          ...unavailable,
          ...ERROR_RESPONSES,
        },
      },
    },
    () => libvirt(() => vmStats.sample()),
  );

  app.post<{ Params: { uuid: string; action: VmAction }; Querystring: { confirm?: boolean } }>(
    '/v1/vms/:uuid/:action',
    {
      schema: {
        operationId: 'runVmAction',
        summary:
          'Start, shut down, reboot, pause, resume or force-stop a VM (operator; audited). ' +
          'forceStop is a power cut and needs confirm=true.',
        security: [{ device: [] }],
        params: Type.Object({
          uuid: Type.String({ pattern: VM_UUID.source }),
          action: Type.Enum([...VM_ACTIONS], { type: 'string' }),
        }),
        querystring: Type.Object({ confirm: Type.Optional(Type.Boolean()) }),
        response: {
          200: {
            description: 'Done',
            ...Type.Object({
              uuid: Type.String(),
              action: Type.Enum([...VM_ACTIONS], { type: 'string' }),
              /** False when the VM already was in a state the action leaves it in. */
              changed: Type.Boolean(),
              vm: Nullable(VmInfo),
            }),
          },
          400: error('forceStop without confirm=true'),
          404: error('No such VM'),
          409: error('libvirt refused'),
          ...unavailable,
          ...ERROR_RESPONSES,
        },
      },
    },
    ({ params: { uuid, action }, query: { confirm } }) =>
      libvirt(async () => {
        if (action === 'forceStop' && confirm !== true) {
          throw new HttpError(400, 'Force stop cuts the power: send confirm=true');
        }
        const vm = (await listVms(virsh)).find((candidate) => candidate.uuid === uuid);
        if (!vm) throw new HttpError(404, 'No such VM');
        const changed = await runVmAction(virsh, vm, action);
        const after = (await listVms(virsh)).find((candidate) => candidate.uuid === uuid) ?? null;
        return { uuid, action, changed, vm: after };
      }),
  );
}
