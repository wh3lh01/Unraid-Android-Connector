import { request } from 'node:http';

import type { FileSource } from './file-source.ts';
import { InvalidSourceError } from './file-source.ts';

/**
 * The Docker Engine API over its Unix socket. No shell and no docker CLI: every
 * call is one HTTP request with a timeout and a cap on what it reads.
 */
export interface DockerResponse {
  readonly status: number;
  readonly body: Buffer;
  /** The body was cut at `maxBytes`. */
  readonly truncated: boolean;
}

export interface DockerRequestOptions {
  readonly timeoutMs: number;
  readonly maxBytes: number;
}

export interface DockerTransport {
  request(
    method: 'GET' | 'POST',
    path: string,
    options: DockerRequestOptions,
  ): Promise<DockerResponse>;
}

/** The engine could not be reached: Docker is disabled or the array is stopped. */
export class DockerUnavailableError extends Error {
  readonly code: string | undefined;

  constructor(message: string, code?: string) {
    super(message);
    this.code = code;
  }
}

export const DOCKER_SOCKET = '/var/run/docker.sock';

export function createSocketTransport(socketPath: string): DockerTransport {
  return {
    request: (method, path, { timeoutMs, maxBytes }) =>
      new Promise((resolve, reject) => {
        let settled = false;
        const settle = (outcome: () => void) => {
          if (settled) return;
          settled = true;
          outcome();
        };
        const req = request(
          { socketPath, path, method, headers: { host: 'docker' }, timeout: timeoutMs },
          (res) => {
            const chunks: Buffer[] = [];
            let size = 0;
            const done = (truncated: boolean) =>
              settle(() =>
                resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks), truncated }),
              );
            res.on('data', (chunk: Buffer) => {
              if (settled) return;
              const room = maxBytes - size;
              if (chunk.length >= room) {
                chunks.push(chunk.subarray(0, room));
                size = maxBytes;
                done(true);
                req.destroy();
                return;
              }
              chunks.push(chunk);
              size += chunk.length;
            });
            res.on('end', () => done(false));
            res.on('error', (error) => settle(() => reject(error)));
          },
        );
        req.on('timeout', () => req.destroy(new Error('Docker did not answer in time')));
        req.on('error', (error: NodeJS.ErrnoException) =>
          settle(() => reject(new DockerUnavailableError(error.message, error.code))),
        );
        req.end();
      }),
  };
}

// ---------------------------------------------------------------------------
// What the agent serves. Never the environment, labels at large, or mounts:
// those carry passwords and keys.

export type ContainerState =
  | 'created'
  | 'running'
  | 'paused'
  | 'restarting'
  | 'removing'
  | 'exited'
  | 'dead';

export interface Port {
  readonly privatePort: number;
  readonly publicPort: number | null;
  readonly protocol: string;
}

export interface Container {
  readonly id: string;
  readonly name: string;
  readonly image: string;
  readonly state: ContainerState;
  /** Docker's own wording, e.g. "Up 35 hours (healthy)". */
  readonly status: string;
  readonly health: 'healthy' | 'unhealthy' | 'starting' | null;
  readonly createdAt: string | null;
  readonly network: string | null;
  readonly ports: Port[];
  /** The Unraid template's WebUI with ports resolved; `[IP]` is left to the client. */
  readonly webUi: string | null;
  readonly iconUrl: string | null;
  /** Null when Unraid's autostart list could not be read. */
  readonly autostart: boolean | null;
  /** Created from an Unraid template (Docker Manager). */
  readonly managed: boolean;
}

/** Docker names: what `docker run --name` accepts. */
export const CONTAINER_NAME = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/;

const STATES = new Set<string>([
  'created',
  'running',
  'paused',
  'restarting',
  'removing',
  'exited',
  'dead',
]);

const LIST_TIMEOUT_MS = 10 * 1000;
const LIST_MAX_BYTES = 8 * 1024 * 1024;
const AUTOSTART_FILE = '/var/lib/docker/unraid-autostart';

type Json = Record<string, unknown>;

const isObject = (value: unknown): value is Json =>
  typeof value === 'object' && value !== null && !Array.isArray(value);
const text = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const integer = (value: unknown): number | null =>
  typeof value === 'number' && Number.isFinite(value) ? Math.trunc(value) : null;

/** A 2xx JSON body, or the error the caller should report. */
function json(response: DockerResponse, what: string): unknown {
  if (response.status < 200 || response.status > 299) {
    throw new DockerApiError(response.status, errorMessage(response));
  }
  if (response.truncated) throw new InvalidSourceError(`${what}: response too large`);
  try {
    return JSON.parse(response.body.toString('utf8'));
  } catch {
    throw new InvalidSourceError(`${what}: not JSON`);
  }
}

/** Docker answered with an error status. */
export class DockerApiError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

function errorMessage(response: DockerResponse): string {
  try {
    const parsed = JSON.parse(response.body.toString('utf8')) as unknown;
    if (isObject(parsed) && typeof parsed.message === 'string') {
      return parsed.message.slice(0, 200);
    }
  } catch {
    // fall through
  }
  return `Docker answered ${response.status}`;
}

export async function pingDocker(docker: DockerTransport): Promise<void> {
  const response = await docker.request('GET', '/_ping', { timeoutMs: 3000, maxBytes: 64 });
  if (response.status !== 200) throw new DockerApiError(response.status, 'Docker is not ready');
}

function parseHealth(status: string): Container['health'] {
  const match = /\((healthy|unhealthy|health: starting)\)/.exec(status);
  if (!match) return null;
  return match[1] === 'health: starting' ? 'starting' : (match[1] as 'healthy' | 'unhealthy');
}

function parsePorts(value: unknown): Port[] {
  if (!Array.isArray(value)) return [];
  const seen = new Map<string, Port>();
  for (const entry of value) {
    if (!isObject(entry)) continue;
    const privatePort = integer(entry.PrivatePort);
    if (privatePort === null) continue;
    const port: Port = {
      privatePort,
      publicPort: integer(entry.PublicPort),
      protocol: text(entry.Type) ?? 'tcp',
    };
    // Docker lists a mapping once per address family.
    seen.set(`${port.privatePort}/${port.publicPort}/${port.protocol}`, port);
  }
  return [...seen.values()].sort(
    (a, b) => a.privatePort - b.privatePort || (a.publicPort ?? 0) - (b.publicPort ?? 0),
  );
}

/** `http://[IP]:[PORT:8080]/` with 8080 replaced by the port it is published on. */
export function resolveWebUi(template: string | null, ports: readonly Port[]): string | null {
  if (!template) return null;
  const resolved = template.replace(/\[PORT:(\d{1,5})\]/g, (_, inside: string) => {
    const mapped = ports.find((port) => port.privatePort === Number(inside) && port.publicPort);
    return String(mapped?.publicPort ?? inside);
  });
  return /^https?:\/\/[^\s]+$/i.test(resolved) ? resolved : null;
}

const httpsUrl = (value: string | null) =>
  value && /^https:\/\/[^\s]+$/i.test(value) && value.length <= 2048 ? value : null;

/** One name per line, optionally followed by a start delay in seconds. */
export async function readAutostart(source: FileSource): Promise<Set<string> | null> {
  try {
    const content = await source.readText(AUTOSTART_FILE);
    return new Set(
      content
        .split('\n')
        .map((line) => line.trim().split(/\s+/)[0] ?? '')
        .filter((name) => name.length > 0),
    );
  } catch (error) {
    // Docker Manager writes it on the first start; until then nothing autostarts.
    return (error as { code?: unknown }).code === 'ENOENT' ? new Set() : null;
  }
}

function parseContainer(entry: Json, autostart: Set<string> | null): Container | null {
  const id = text(entry.Id);
  const names = Array.isArray(entry.Names) ? entry.Names : [];
  const name = text(names[0])?.replace(/^\//, '');
  const state = text(entry.State);
  if (!id || !name || !state || !STATES.has(state)) return null;
  const labels = isObject(entry.Labels) ? entry.Labels : {};
  const ports = parsePorts(entry.Ports);
  const status = text(entry.Status) ?? '';
  const created = integer(entry.Created);
  const hostConfig = isObject(entry.HostConfig) ? entry.HostConfig : {};
  return {
    id: id.slice(0, 12),
    name,
    image: text(entry.Image) ?? '',
    state: state as ContainerState,
    status,
    health: parseHealth(status),
    createdAt: created === null ? null : new Date(created * 1000).toISOString(),
    network: text(hostConfig.NetworkMode),
    ports,
    webUi: resolveWebUi(text(labels['net.unraid.docker.webui']), ports),
    iconUrl: httpsUrl(text(labels['net.unraid.docker.icon'])),
    autostart: autostart ? autostart.has(name) : null,
    managed: labels['net.unraid.docker.managed'] === 'dockerman',
  };
}

export async function listContainers(
  docker: DockerTransport,
  source: FileSource,
): Promise<Container[]> {
  const [response, autostart] = await Promise.all([
    docker.request('GET', '/containers/json?all=1', {
      timeoutMs: LIST_TIMEOUT_MS,
      maxBytes: LIST_MAX_BYTES,
    }),
    readAutostart(source),
  ]);
  const body = json(response, 'containers');
  if (!Array.isArray(body)) throw new InvalidSourceError('containers: not a list');
  return body
    .filter(isObject)
    .map((entry) => parseContainer(entry, autostart))
    .filter((container): container is Container => container !== null)
    .sort((a, b) => a.name.localeCompare(b.name, 'en', { sensitivity: 'base' }));
}

// ---------------------------------------------------------------------------
// Start, stop, restart

export type ContainerAction = 'start' | 'stop' | 'restart';
export const CONTAINER_ACTIONS: readonly ContainerAction[] = ['start', 'stop', 'restart'];

/** Seconds Docker waits for a clean exit before it kills the container. */
const STOP_GRACE_SECONDS = 10;
const ACTION_TIMEOUT_MS = (STOP_GRACE_SECONDS + 10) * 1000;

/** True when Docker changed something; false when it was already so (304). */
export async function runContainerAction(
  docker: DockerTransport,
  name: string,
  action: ContainerAction,
): Promise<boolean> {
  if (!CONTAINER_NAME.test(name)) throw new DockerApiError(400, 'Invalid container name');
  const query = action === 'start' ? '' : `?t=${STOP_GRACE_SECONDS}`;
  const response = await docker.request(
    'POST',
    `/containers/${encodeURIComponent(name)}/${action}${query}`,
    { timeoutMs: ACTION_TIMEOUT_MS, maxBytes: 64 * 1024 },
  );
  if (response.status === 304) return false;
  if (response.status >= 200 && response.status <= 299) return true;
  throw new DockerApiError(response.status, errorMessage(response));
}

// ---------------------------------------------------------------------------
// Logs

export interface LogLine {
  readonly stream: 'stdout' | 'stderr';
  readonly at: string | null;
  readonly text: string;
}

export interface Logs {
  readonly lines: LogLine[];
  /** Lines were left out to stay within the size limit. */
  readonly truncated: boolean;
}

const LOG_TIMEOUT_MS = 15 * 1000;
const LOG_MAX_BYTES = 2 * 1024 * 1024;
const MAX_LINE_CHARS = 2000;
// Colours and cursor moves, then any other control character but tab.
// eslint-disable-next-line no-control-regex
const ESCAPES = /\x1b\[[0-?]*[ -/]*[@-~]|\x1b[@-_]|[\x00-\x08\x0b-\x1f\x7f]/g;

function toLine(stream: LogLine['stream'], raw: string): LogLine | null {
  const line = raw.endsWith('\r') ? raw.slice(0, -1) : raw;
  if (line.length === 0) return null;
  const match = /^(\d{4}-\d\d-\d\dT[\d:.]+Z) ?/.exec(line);
  const body = match ? line.slice(match[0].length) : line;
  const at = match ? new Date(match[1]!) : null;
  return {
    stream,
    at: at && !Number.isNaN(at.getTime()) ? at.toISOString() : null,
    text: body.replace(ESCAPES, '').slice(0, MAX_LINE_CHARS),
  };
}

/**
 * Without a TTY Docker frames each entry: one byte for the stream (1 stdout,
 * 2 stderr), three zero bytes, then the length as a big-endian uint32.
 */
export function parseLogStream(body: Buffer, tty: boolean): LogLine[] {
  const lines: LogLine[] = [];
  const push = (stream: LogLine['stream'], chunk: string) => {
    for (const raw of chunk.split('\n')) {
      const line = toLine(stream, raw);
      if (line) lines.push(line);
    }
  };
  if (tty) {
    push('stdout', body.toString('utf8'));
    return lines;
  }
  let offset = 0;
  while (offset + 8 <= body.length) {
    const kind = body[offset];
    const size = body.readUInt32BE(offset + 4);
    if (offset + 8 + size > body.length) break; // cut off at the size limit
    push(kind === 2 ? 'stderr' : 'stdout', body.toString('utf8', offset + 8, offset + 8 + size));
    offset += 8 + size;
  }
  return lines;
}

async function isTty(docker: DockerTransport, name: string): Promise<boolean> {
  const response = await docker.request('GET', `/containers/${encodeURIComponent(name)}/json`, {
    timeoutMs: LIST_TIMEOUT_MS,
    maxBytes: 4 * 1024 * 1024,
  });
  const body = json(response, 'inspect');
  // Only this flag is read; the rest (environment included) is dropped here.
  const config = isObject(body) && isObject(body.Config) ? body.Config : {};
  return config.Tty === true;
}

/** The last `tail` lines of stdout and stderr, oldest first. */
export async function readLogs(
  docker: DockerTransport,
  name: string,
  tail: number,
): Promise<Logs> {
  if (!CONTAINER_NAME.test(name)) throw new DockerApiError(400, 'Invalid container name');
  const tty = await isTty(docker, name);
  // A cut body would lose the newest lines, so ask for fewer until it fits.
  for (let lines = tail; ; lines = Math.floor(lines / 4)) {
    const response = await docker.request(
      'GET',
      `/containers/${encodeURIComponent(name)}/logs?stdout=1&stderr=1&timestamps=1&tail=${lines}`,
      { timeoutMs: LOG_TIMEOUT_MS, maxBytes: LOG_MAX_BYTES },
    );
    if (response.status < 200 || response.status > 299) {
      throw new DockerApiError(response.status, errorMessage(response));
    }
    if (!response.truncated || lines <= 1) {
      return {
        lines: parseLogStream(response.body, tty),
        truncated: response.truncated || lines < tail,
      };
    }
  }
}

// ---------------------------------------------------------------------------
// Resource use

export interface StatsSample {
  /** Container CPU time and the host's, in nanoseconds. */
  readonly cpuNs: number;
  readonly systemNs: number | null;
  readonly onlineCpus: number;
  readonly memoryBytes: number;
  readonly memoryLimitBytes: number | null;
  readonly rxBytes: number;
  readonly txBytes: number;
  readonly readBytes: number;
  readonly writeBytes: number;
}

const STATS_TIMEOUT_MS = 5 * 1000;
const num = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) ? value : 0);

/** One reading; `one-shot` skips the second sample Docker would wait a second for. */
export async function readStats(docker: DockerTransport, id: string): Promise<StatsSample> {
  if (!/^[0-9a-f]{12,64}$/.test(id)) throw new DockerApiError(400, 'Invalid container id');
  const response = await docker.request(
    'GET',
    `/containers/${id}/stats?stream=false&one-shot=true`,
    { timeoutMs: STATS_TIMEOUT_MS, maxBytes: 256 * 1024 },
  );
  const body = json(response, 'stats');
  if (!isObject(body)) throw new InvalidSourceError('stats: not an object');
  const cpu = isObject(body.cpu_stats) ? body.cpu_stats : {};
  const usage = isObject(cpu.cpu_usage) ? cpu.cpu_usage : {};
  const memory = isObject(body.memory_stats) ? body.memory_stats : {};
  const memoryDetail = isObject(memory.stats) ? memory.stats : {};
  // As `docker stats`: page cache that can be dropped does not count.
  const cache = num(memoryDetail.inactive_file ?? memoryDetail.total_inactive_file);
  let rxBytes = 0;
  let txBytes = 0;
  for (const network of Object.values(isObject(body.networks) ? body.networks : {})) {
    if (!isObject(network)) continue;
    rxBytes += num(network.rx_bytes);
    txBytes += num(network.tx_bytes);
  }
  let readBytes = 0;
  let writeBytes = 0;
  const blkio = isObject(body.blkio_stats) ? body.blkio_stats : {};
  for (const entry of Array.isArray(blkio.io_service_bytes_recursive)
    ? blkio.io_service_bytes_recursive
    : []) {
    if (!isObject(entry)) continue;
    const op = String(entry.op).toLowerCase();
    if (op === 'read') readBytes += num(entry.value);
    if (op === 'write') writeBytes += num(entry.value);
  }
  const limit = num(memory.limit);
  return {
    cpuNs: num(usage.total_usage),
    systemNs: typeof cpu.system_cpu_usage === 'number' ? cpu.system_cpu_usage : null,
    onlineCpus: num(cpu.online_cpus) || (Array.isArray(usage.percpu_usage) ? usage.percpu_usage.length : 1),
    memoryBytes: Math.max(0, num(memory.usage) - cache),
    memoryLimitBytes: limit > 0 ? limit : null,
    rxBytes,
    txBytes,
    readBytes,
    writeBytes,
  };
}
