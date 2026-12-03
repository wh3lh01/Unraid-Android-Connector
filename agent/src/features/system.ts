import type { FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import type { FileSource } from '../adapters/file-source.ts';
import {
  readCpuTimes,
  readLoadAverage,
  readMemoryInfo,
  readNetworkCounters,
  readUptimeSeconds,
  type CpuTimes,
  type InterfaceCounters,
} from '../adapters/proc.ts';
import { ERROR_RESPONSES } from '../core/http.ts';

const Rate = Type.Union([Type.Number(), Type.Null()]);

export const SystemSnapshot = Type.Object({
  uptimeSeconds: Type.Integer(),
  cpu: Type.Object({
    cores: Type.Integer(),
    /** Null until there are two samples to compare. */
    usagePercent: Rate,
  }),
  memory: Type.Object({
    totalBytes: Type.Integer(),
    availableBytes: Type.Integer(),
    usedBytes: Type.Integer(),
  }),
  load: Type.Object({ one: Type.Number(), five: Type.Number(), fifteen: Type.Number() }),
  network: Type.Array(
    Type.Object({
      name: Type.String(),
      rxBytesPerSecond: Rate,
      txBytesPerSecond: Rate,
    }),
  ),
});

export type SystemSnapshot = Static<typeof SystemSnapshot>;

/**
 * Rates over less than this are noise; callers get the previous snapshot. Just
 * under the fastest pace a client may ask for (half a second).
 */
const MIN_INTERVAL_MS = 400;

interface Sample {
  readonly at: number;
  readonly cpu: CpuTimes;
  readonly network: readonly InterfaceCounters[];
}

export interface SystemMonitor {
  snapshot(): Promise<SystemSnapshot>;
}

function perSecond(now: number, before: number | undefined, seconds: number): number | null {
  // Counters reset when an interface comes back; skip that interval.
  if (before === undefined || now < before) return null;
  return Math.round((now - before) / seconds);
}

/**
 * CPU use and network rates are differences between two readings, so the
 * monitor keeps the last one. Every caller shares it: the HTTP route and the
 * live channel see the same numbers.
 */
export function createSystemMonitor(
  source: FileSource,
  now: () => number = Date.now,
): SystemMonitor {
  let previous: Sample | null = null;
  let last: { at: number; snapshot: SystemSnapshot } | null = null;
  let pending: Promise<SystemSnapshot> | null = null;

  async function measure(): Promise<SystemSnapshot> {
    const [uptimeSeconds, cpu, memory, load, network] = await Promise.all([
      readUptimeSeconds(source),
      readCpuTimes(source),
      readMemoryInfo(source),
      readLoadAverage(source),
      readNetworkCounters(source),
    ]);
    const sample: Sample = { at: now(), cpu, network };
    const before = previous;
    previous = sample;
    const seconds = before ? (sample.at - before.at) / 1000 : 0;
    const ticks = before ? cpu.total - before.cpu.total : 0;
    const snapshot: SystemSnapshot = {
      uptimeSeconds,
      cpu: {
        cores: cpu.cores,
        usagePercent:
          before && ticks > 0
            ? Math.round((1 - (cpu.idle - before.cpu.idle) / ticks) * 1000) / 10
            : null,
      },
      memory: { ...memory, usedBytes: memory.totalBytes - memory.availableBytes },
      load,
      network: network.map(({ name, rxBytes, txBytes }) => {
        const old = before?.network.find((counters) => counters.name === name);
        return {
          name,
          rxBytesPerSecond: seconds > 0 ? perSecond(rxBytes, old?.rxBytes, seconds) : null,
          txBytesPerSecond: seconds > 0 ? perSecond(txBytes, old?.txBytes, seconds) : null,
        };
      }),
    };
    last = { at: sample.at, snapshot };
    return snapshot;
  }

  return {
    snapshot() {
      if (last && now() - last.at < MIN_INTERVAL_MS) return Promise.resolve(last.snapshot);
      pending ??= measure().finally(() => (pending = null));
      return pending;
    },
  };
}

export function registerSystem(app: FastifyInstance, monitor: SystemMonitor): void {
  app.get(
    '/v1/system',
    {
      schema: {
        operationId: 'getSystem',
        summary: 'CPU, memory, load, uptime and network rates',
        security: [{ device: [] }],
        response: { 200: { description: 'System snapshot', ...SystemSnapshot }, ...ERROR_RESPONSES },
      },
    },
    () => monitor.snapshot(),
  );
}
