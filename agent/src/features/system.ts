import type { FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import type { FileSource } from '../adapters/file-source.ts';
import {
  findSensors,
  readDockerBytes,
  readTemperatures,
  readVmBytes,
  readZfsArcBytes,
  type Sensor,
} from '../adapters/hardware.ts';
import {
  readCpuInfo,
  readCpuTimes,
  readLoadAverage,
  readMemoryInfo,
  readNetworkCounters,
  readUptimeSeconds,
  type CpuTimes,
  type InterfaceCounters,
  type Ticks,
} from '../adapters/proc.ts';
import { ERROR_RESPONSES } from '../core/http.ts';

const Rate = Type.Union([Type.Number(), Type.Null()]);
const Bytes = Type.Union([Type.Integer(), Type.Null()]);

export const SystemSnapshot = Type.Object({
  uptimeSeconds: Type.Integer(),
  cpu: Type.Object({
    cores: Type.Integer(),
    /** Null until there are two samples to compare. */
    usagePercent: Rate,
    /** Per logical CPU, by number; null until two samples. */
    threads: Type.Array(Rate),
    /** The average current clock, when the kernel reports it. */
    mhz: Rate,
  }),
  memory: Type.Object({
    totalBytes: Type.Integer(),
    availableBytes: Type.Integer(),
    usedBytes: Type.Integer(),
    freeBytes: Type.Integer(),
    /** Page cache and reclaimable kernel memory. */
    cacheBytes: Type.Integer(),
    /** Held by the ZFS cache (ARC); null without ZFS. */
    zfsBytes: Bytes,
    /** Held by containers and VMs for themselves; null where it cannot be told. */
    dockerBytes: Bytes,
    vmsBytes: Bytes,
  }),
  temperatures: Type.Array(
    Type.Object({
      chip: Type.String(),
      kind: Type.Enum(['cpu', 'board', 'gpu', 'other'], { type: 'string' }),
      label: Type.String(),
      celsius: Type.Number(),
    }),
  ),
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
/** Sensors are looked for again this often, in case a driver loaded since. */
const SENSORS_EVERY_MS = 5 * 60 * 1000;
/** Reading every CPU's clock costs more than the rest; it changes slowly. */
const CLOCK_EVERY_MS = 5 * 1000;

interface Sample {
  readonly at: number;
  readonly cpu: CpuTimes;
  readonly network: readonly InterfaceCounters[];
}

export interface SystemMonitor {
  snapshot(): Promise<SystemSnapshot>;
}

/** The busy share of the ticks between two readings, to a tenth of a percent. */
function busyPercent(now: Ticks, before: Ticks | undefined): number | null {
  if (!before) return null;
  const ticks = now.total - before.total;
  if (ticks <= 0) return null;
  return Math.round((1 - (now.idle - before.idle) / ticks) * 1000) / 10;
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
  let sensors: { at: number; list: Promise<Sensor[]> } | null = null;
  let clock: { at: number; mhz: Promise<number | null> } | null = null;

  /** Neither is needed for the rest, so neither failing fails the snapshot. */
  function sensorList(at: number): Promise<Sensor[]> {
    if (!sensors || at - sensors.at >= SENSORS_EVERY_MS) {
      sensors = { at, list: findSensors(source).catch(() => []) };
    }
    return sensors.list;
  }

  function clockMhz(at: number): Promise<number | null> {
    if (!clock || at - clock.at >= CLOCK_EVERY_MS) {
      clock = {
        at,
        mhz: readCpuInfo(source).then(
          (info) => info.mhz,
          () => null,
        ),
      };
    }
    return clock.mhz;
  }

  async function measure(): Promise<SystemSnapshot> {
    const at = now();
    const [uptimeSeconds, cpu, memory, load, network] = await Promise.all([
      readUptimeSeconds(source),
      readCpuTimes(source),
      readMemoryInfo(source),
      readLoadAverage(source),
      readNetworkCounters(source),
    ]);
    const [mhz, zfsBytes, dockerBytes, vmsBytes, temperatures] = await Promise.all([
      clockMhz(at),
      readZfsArcBytes(source),
      readDockerBytes(source),
      readVmBytes(source),
      sensorList(at).then((list) => readTemperatures(source, list)),
    ]);
    const sample: Sample = { at: now(), cpu, network };
    const before = previous;
    previous = sample;
    const seconds = before ? (sample.at - before.at) / 1000 : 0;
    const snapshot: SystemSnapshot = {
      uptimeSeconds,
      cpu: {
        cores: cpu.cores,
        usagePercent: busyPercent(cpu, before?.cpu),
        threads: cpu.threads.map((ticks, index) => busyPercent(ticks, before?.cpu.threads[index])),
        mhz,
      },
      memory: {
        ...memory,
        usedBytes: memory.totalBytes - memory.availableBytes,
        zfsBytes,
        dockerBytes,
        vmsBytes,
      },
      temperatures,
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
