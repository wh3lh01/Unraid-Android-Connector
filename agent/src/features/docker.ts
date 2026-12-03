import type { FastifyInstance } from 'fastify';
import { Type, type TSchema } from 'typebox';

import {
  CONTAINER_ACTIONS,
  CONTAINER_NAME,
  DockerApiError,
  DockerUnavailableError,
  listContainers,
  readLogs,
  readStats,
  runContainerAction,
  type Container,
  type ContainerAction,
  type DockerTransport,
  type StatsSample,
} from '../adapters/docker.ts';
import { InvalidSourceError, type FileSource } from '../adapters/file-source.ts';
import { ERROR_RESPONSES, HttpError } from '../core/http.ts';

const Nullable = <T extends TSchema>(schema: T) => Type.Union([schema, Type.Null()]);

export const ContainerInfo = Type.Object({
  id: Type.String(),
  name: Type.String(),
  image: Type.String(),
  state: Type.Enum(['created', 'running', 'paused', 'restarting', 'removing', 'exited', 'dead'], {
    type: 'string',
  }),
  status: Type.String(),
  health: Nullable(Type.Enum(['healthy', 'unhealthy', 'starting'], { type: 'string' })),
  createdAt: Nullable(Type.String({ format: 'date-time' })),
  network: Nullable(Type.String()),
  ports: Type.Array(
    Type.Object({
      privatePort: Type.Integer(),
      publicPort: Nullable(Type.Integer()),
      protocol: Type.String(),
    }),
  ),
  webUi: Nullable(Type.String()),
  iconUrl: Nullable(Type.String()),
  autostart: Nullable(Type.Boolean()),
  managed: Type.Boolean(),
});

export const ContainerList = Type.Array(ContainerInfo);

const Rate = Nullable(Type.Integer());

export const ContainerStats = Type.Object({
  name: Type.String(),
  /** As `docker stats`: 100 is one whole core. Null until two readings. */
  cpuPercent: Nullable(Type.Number()),
  memoryBytes: Type.Integer(),
  memoryLimitBytes: Nullable(Type.Integer()),
  rxBytesPerSecond: Rate,
  txBytesPerSecond: Rate,
  readBytesPerSecond: Rate,
  writeBytesPerSecond: Rate,
});

export interface ContainerStats {
  name: string;
  cpuPercent: number | null;
  memoryBytes: number;
  memoryLimitBytes: number | null;
  rxBytesPerSecond: number | null;
  txBytesPerSecond: number | null;
  readBytesPerSecond: number | null;
  writeBytesPerSecond: number | null;
}

const ActionResult = Type.Object({
  name: Type.String(),
  action: Type.Enum(['start', 'stop', 'restart'], { type: 'string' }),
  /** False when the container already was in that state. */
  changed: Type.Boolean(),
  container: Nullable(ContainerInfo),
});

const LogsBody = Type.Object({
  name: Type.String(),
  truncated: Type.Boolean(),
  lines: Type.Array(
    Type.Object({
      stream: Type.Enum(['stdout', 'stderr'], { type: 'string' }),
      at: Nullable(Type.String({ format: 'date-time' })),
      text: Type.String(),
    }),
  ),
});

const NameParams = Type.Object({ name: Type.String({ pattern: CONTAINER_NAME.source }) });

const error = (status: number, description: string) => ({
  ...ERROR_RESPONSES[401],
  description,
});

/** What the client is told; Docker's own failures are logged, not echoed. */
export function toHttpError(cause: unknown): HttpError {
  if (cause instanceof HttpError) return cause;
  if (cause instanceof DockerUnavailableError) return new HttpError(503, 'Docker is not running');
  if (cause instanceof DockerApiError) {
    if (cause.status === 404) return new HttpError(404, 'No such container');
    if (cause.status === 400) return new HttpError(400, cause.message);
    if (cause.status === 409) return new HttpError(409, cause.message);
  }
  if (cause instanceof InvalidSourceError || cause instanceof DockerApiError) {
    console.error('Docker failed:', cause);
    return new HttpError(502, 'Docker failed');
  }
  console.error('Docker failed:', cause);
  return new HttpError(503, 'Docker is not running');
}

async function docker<T>(task: () => Promise<T>): Promise<T> {
  try {
    return await task();
  } catch (cause) {
    throw toHttpError(cause);
  }
}

// ---------------------------------------------------------------------------

export interface ContainerStatsMonitor {
  sample(): Promise<ContainerStats[]>;
  /** Forgets the previous readings, so nothing is held while nobody watches. */
  reset(): void;
  /** Resets once nobody has asked for `idleMs`. */
  releaseIfIdle(idleMs?: number): void;
}

const MIN_INTERVAL_MS = 1000;
/** Readings older than this make poor rates anyway. */
export const STATS_IDLE_MS = 10 * 1000;
const PARALLEL_READS = 4;

async function mapLimited<T, R>(items: readonly T[], limit: number, task: (item: T) => Promise<R>) {
  const results: R[] = new Array(items.length);
  let next = 0;
  const worker = async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await task(items[index]!);
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
  return results;
}

/**
 * CPU and rates are differences between two readings per container. Readings
 * of stopped or removed containers are dropped on the next sample.
 */
export function createContainerStatsMonitor(
  transport: DockerTransport,
  source: FileSource,
  now: () => number = Date.now,
): ContainerStatsMonitor {
  let previous = new Map<string, { at: number; sample: StatsSample }>();
  let last: { at: number; stats: ContainerStats[] } | null = null;
  let pending: Promise<ContainerStats[]> | null = null;

  async function measure(): Promise<ContainerStats[]> {
    const running = (await listContainers(transport, source)).filter(
      (container) => container.state === 'running',
    );
    const readings = await mapLimited(running, PARALLEL_READS, (container) =>
      readStats(transport, container.id).then(
        (sample) => ({ container, sample, at: now() }),
        (cause: unknown) => {
          // It may have stopped since the list; leave it out this time.
          if (!(cause instanceof DockerApiError)) throw cause;
          return null;
        },
      ),
    );
    const next = new Map<string, { at: number; sample: StatsSample }>();
    const stats: ContainerStats[] = [];
    for (const reading of readings) {
      if (!reading) continue;
      const { container, sample, at } = reading;
      next.set(container.id, { at, sample });
      const before = previous.get(container.id);
      const seconds = before ? (at - before.at) / 1000 : 0;
      const rate = (current: number, old: number | undefined) =>
        seconds > 0 && old !== undefined && current >= old
          ? Math.round((current - old) / seconds)
          : null;
      stats.push({
        name: container.name,
        cpuPercent: before ? cpuPercent(before.sample, sample, seconds) : null,
        memoryBytes: Math.round(sample.memoryBytes),
        memoryLimitBytes: sample.memoryLimitBytes === null ? null : Math.round(sample.memoryLimitBytes),
        rxBytesPerSecond: rate(sample.rxBytes, before?.sample.rxBytes),
        txBytesPerSecond: rate(sample.txBytes, before?.sample.txBytes),
        readBytesPerSecond: rate(sample.readBytes, before?.sample.readBytes),
        writeBytesPerSecond: rate(sample.writeBytes, before?.sample.writeBytes),
      });
    }
    previous = next;
    last = { at: now(), stats };
    return stats;
  }

  return {
    sample() {
      if (last && now() - last.at < MIN_INTERVAL_MS) return Promise.resolve(last.stats);
      pending ??= measure().finally(() => (pending = null));
      return pending;
    },
    reset() {
      previous = new Map();
      last = null;
    },
    releaseIfIdle(idleMs = STATS_IDLE_MS) {
      if (last && !pending && now() - last.at >= idleMs) this.reset();
    },
  };
}

function cpuPercent(before: StatsSample, after: StatsSample, seconds: number): number | null {
  const used = after.cpuNs - before.cpuNs;
  if (used < 0) return null; // restarted in between
  let percent: number;
  if (after.systemNs !== null && before.systemNs !== null && after.systemNs > before.systemNs) {
    percent = (used / (after.systemNs - before.systemNs)) * after.onlineCpus * 100;
  } else if (seconds > 0) {
    percent = (used / (seconds * 1e9)) * 100;
  } else {
    return null;
  }
  return Math.round(percent * 10) / 10;
}

// ---------------------------------------------------------------------------

export interface DockerDeps {
  readonly source: FileSource;
  readonly docker: DockerTransport;
  readonly containerStats: ContainerStatsMonitor;
}

const MAX_TAIL = 1000;

export function registerDocker(
  app: FastifyInstance,
  { source, docker: transport, containerStats }: DockerDeps,
): void {
  app.get(
    '/v1/containers',
    {
      schema: {
        operationId: 'getContainers',
        summary: 'Every container with state and Unraid template details; never env or mounts',
        security: [{ device: [] }],
        response: {
          200: { description: 'Containers', ...ContainerList },
          502: error(502, 'Docker gave an unexpected answer'),
          503: error(503, 'Docker is not running'),
          ...ERROR_RESPONSES,
        },
      },
    },
    () => docker(() => listContainers(transport, source)),
  );

  app.get(
    '/v1/containers/stats',
    {
      schema: {
        operationId: 'getContainerStats',
        summary: 'CPU, memory, network and disk rates of running containers',
        security: [{ device: [] }],
        response: {
          200: { description: 'Stats', ...Type.Array(ContainerStats) },
          502: error(502, 'Docker gave an unexpected answer'),
          503: error(503, 'Docker is not running'),
          ...ERROR_RESPONSES,
        },
      },
    },
    () => docker(() => containerStats.sample()),
  );

  app.post<{ Params: { name: string; action: ContainerAction } }>(
    '/v1/containers/:name/:action',
    {
      schema: {
        operationId: 'runContainerAction',
        summary: 'Start, stop or restart a container (operator; audited)',
        security: [{ device: [] }],
        params: Type.Object({
          name: Type.String({ pattern: CONTAINER_NAME.source }),
          action: Type.Enum([...CONTAINER_ACTIONS], { type: 'string' }),
        }),
        response: {
          200: { description: 'Done', ...ActionResult },
          404: error(404, 'No such container'),
          409: error(409, 'Docker refused'),
          502: error(502, 'Docker gave an unexpected answer'),
          503: error(503, 'Docker is not running'),
          ...ERROR_RESPONSES,
        },
      },
    },
    ({ params: { name, action } }) =>
      docker(async () => {
        const changed = await runContainerAction(transport, name, action);
        const container: Container | null =
          (await listContainers(transport, source)).find((candidate) => candidate.name === name) ??
          null;
        return { name, action, changed, container };
      }),
  );

  app.get<{ Params: { name: string }; Querystring: { tail?: number } }>(
    '/v1/containers/:name/logs',
    {
      // Logs often print tokens and passwords: operators only, and audited.
      config: { access: 'operator' },
      schema: {
        operationId: 'getContainerLogs',
        summary: 'The last lines of stdout and stderr (operator; audited)',
        security: [{ device: [] }],
        params: NameParams,
        querystring: Type.Object({
          tail: Type.Optional(Type.Integer({ minimum: 1, maximum: MAX_TAIL, default: 200 })),
        }),
        response: {
          200: { description: 'Log lines, oldest first', ...LogsBody },
          404: error(404, 'No such container'),
          502: error(502, 'Docker gave an unexpected answer'),
          503: error(503, 'Docker is not running'),
          ...ERROR_RESPONSES,
        },
      },
    },
    ({ params: { name }, query: { tail = 200 } }) =>
      docker(async () => ({ name, ...(await readLogs(transport, name, tail)) })),
  );
}
