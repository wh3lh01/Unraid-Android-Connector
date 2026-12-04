import type { FastifyInstance } from 'fastify';
import type { WebSocket } from 'ws';

import { listContainers, type DockerTransport } from '../adapters/docker.ts';
import { readArrayState, readDisks } from '../adapters/emhttp.ts';
import type { FileSource } from '../adapters/file-source.ts';
import type { DeviceRegistry } from '../core/devices.ts';
import { ERROR_RESPONSES } from '../core/http.ts';
import { API_VERSION } from '../version.ts';
import { listVms, type Virsh } from '../adapters/libvirt.ts';
import type { NotificationReader } from '../adapters/notifications.ts';
import { STATS_IDLE_MS, type ContainerStatsMonitor } from './docker.ts';
import type { VmStatsMonitor } from './vms.ts';
import type { SystemMonitor } from './system.ts';

const HEARTBEAT_MS = 30 * 1000;
/**
 * The clock every client's pace is counted in. Figures that move (system,
 * container and VM stats) go out at the pace the client asked for; state
 * (array, disks, containers, VMs) at most every few seconds, and only on change.
 */
const TICK_MS = 500;
/** The pace of a client that does not ask for one: two seconds. */
const DEFAULT_EVERY_TICKS = 4;
/** State is read at most this often (three seconds), whatever the pace. */
const STATE_EVERY_TICKS = 6;
/** The paces a client may ask for, in milliseconds. */
export const MIN_INTERVAL_MS = 500;
export const MAX_INTERVAL_MS = 60 * 1000;

export const TOPICS = [
  'system',
  'array',
  'disks',
  'containers',
  'containerStats',
  'vms',
  'vmStats',
  'notifications',
] as const;
type Topic = (typeof TOPICS)[number];
const EVERY_TICK: readonly Topic[] = ['system', 'containerStats', 'vmStats'];

interface Client {
  readonly deviceId: string;
  alive: boolean;
  topics: ReadonlySet<Topic>;
  /** What this client last received per topic, so unchanged state is not resent. */
  readonly sent: Map<Topic, string>;
  /** Its pace, in ticks. */
  everyTicks: number;
  /** The tick at which it is next sent figures, and state. */
  due: number;
  stateDue: number;
}

interface Subscription {
  readonly topics: Set<Topic>;
  /** Absent when the client keeps the default pace. */
  readonly intervalMs: number | undefined;
}

export interface EventsDeps {
  readonly devices: DeviceRegistry;
  readonly source: FileSource;
  readonly monitor: SystemMonitor;
  readonly docker: DockerTransport;
  readonly containerStats: ContainerStatsMonitor;
  readonly virsh: Virsh;
  readonly vmStats: VmStatsMonitor;
  readonly notifications: NotificationReader;
  readonly tickMs?: number | undefined;
}

/**
 * `{"type":"subscribe","topics":[…],"intervalMs":…}` replaces the client's
 * topics and, when given, its pace.
 */
function parseSubscription(data: unknown): Subscription | null {
  try {
    const message = JSON.parse(String(data)) as {
      type?: unknown;
      topics?: unknown;
      intervalMs?: unknown;
    };
    if (message.type !== 'subscribe' || !Array.isArray(message.topics)) return null;
    const topics = new Set<Topic>();
    for (const topic of message.topics) {
      if (!TOPICS.includes(topic as Topic)) return null;
      topics.add(topic as Topic);
    }
    const { intervalMs } = message;
    if (intervalMs === undefined) return { topics, intervalMs: undefined };
    if (
      typeof intervalMs !== 'number' ||
      !Number.isInteger(intervalMs) ||
      intervalMs < MIN_INTERVAL_MS ||
      intervalMs > MAX_INTERVAL_MS
    ) {
      return null;
    }
    return { topics, intervalMs };
  } catch {
    return null;
  }
}

/**
 * Live channel. Nothing is read while nobody listens to a topic, and array or
 * disk updates go out only when emhttp's view changed.
 */
export function registerEvents(
  app: FastifyInstance,
  {
    devices,
    source,
    monitor,
    docker,
    containerStats,
    virsh,
    vmStats,
    notifications,
    tickMs = TICK_MS,
  }: EventsDeps,
): void {
  const clients = new Map<WebSocket, Client>();
  let tick = 0;
  /** One read per topic at a time; clients due meanwhile share it. */
  const reading = new Map<Topic, Promise<string | null>>();

  const read: Record<Topic, () => Promise<unknown>> = {
    system: () => monitor.snapshot(),
    array: () => readArrayState(source),
    disks: () => readDisks(source),
    containers: () => listContainers(docker, source),
    containerStats: () => containerStats.sample(),
    vms: () => listVms(virsh),
    vmStats: () => vmStats.sample(),
    notifications: () => notifications.read(),
  };

  function message(topic: Topic): Promise<string | null> {
    let pending = reading.get(topic);
    if (!pending) {
      pending = read[topic]()
        .then(
          (data) => JSON.stringify({ type: topic, data }),
          (error: unknown) => {
            console.error(`Event ${topic} failed:`, error);
            return null;
          },
        )
        .finally(() => reading.delete(topic));
      reading.set(topic, pending);
    }
    return pending;
  }

  /** Sends the topic to the targets that have not seen it yet. */
  async function publish(topic: Topic, targets: readonly WebSocket[]): Promise<void> {
    if (targets.length === 0) return;
    const text = await message(topic);
    if (text === null) return;
    for (const socket of targets) {
      const client = clients.get(socket);
      if (!client?.topics.has(topic)) continue; // gone, or unsubscribed meanwhile
      if (!EVERY_TICK.includes(topic) && client.sent.get(topic) === text) continue;
      client.sent.set(topic, text);
      socket.send(text);
    }
  }

  /** Stats readings are kept while someone listens, at however slow a pace. */
  function idleMs(topic: Topic): number {
    let slowest = 0;
    for (const client of clients.values()) {
      if (client.topics.has(topic)) slowest = Math.max(slowest, client.everyTicks * tickMs);
    }
    return Math.max(STATS_IDLE_MS, 2 * slowest + tickMs);
  }

  devices.onRevoked((id) => {
    for (const [socket, { deviceId }] of clients) {
      if (deviceId === id) socket.terminate();
    }
  });

  const heartbeat = setInterval(() => {
    for (const [socket, client] of clients) {
      if (!client.alive) {
        socket.terminate();
        continue;
      }
      client.alive = false;
      socket.ping();
    }
  }, HEARTBEAT_MS);
  heartbeat.unref();

  const ticker = setInterval(() => {
    const now = tick++;
    const due = new Map<Topic, WebSocket[]>();
    for (const [socket, client] of clients) {
      if (now < client.due) continue;
      client.due = now + client.everyTicks;
      const state = now >= client.stateDue;
      if (state) client.stateDue = now + Math.max(client.everyTicks, STATE_EVERY_TICKS);
      for (const topic of client.topics) {
        if (!state && !EVERY_TICK.includes(topic)) continue;
        due.set(topic, [...(due.get(topic) ?? []), socket]);
      }
    }
    // Nobody has asked for stats in a while: drop the readings they come from.
    containerStats.releaseIfIdle(idleMs('containerStats'));
    vmStats.releaseIfIdle(idleMs('vmStats'));
    for (const [topic, sockets] of due) void publish(topic, sockets);
  }, tickMs);
  ticker.unref();

  app.addHook('onClose', async () => {
    clearInterval(heartbeat);
    clearInterval(ticker);
  });

  app.get(
    '/v1/events',
    {
      websocket: true,
      schema: {
        operationId: 'events',
        summary:
          'Live events over WebSocket; subscribe to system, array, disks, containers, ' +
          'containerStats, vms, vmStats and notifications',
        security: [{ device: [] }],
        response: ERROR_RESPONSES,
      },
    },
    (socket, request) => {
      const { device } = request;
      if (!device || !devices.isActive(device.id)) {
        socket.terminate();
        return;
      }
      const client: Client = {
        deviceId: device.id,
        alive: true,
        topics: new Set(),
        sent: new Map(),
        everyTicks: DEFAULT_EVERY_TICKS,
        due: tick,
        stateDue: tick,
      };
      clients.set(socket, client);
      socket.on('pong', () => (client.alive = true));
      socket.on('error', () => socket.terminate());
      socket.on('close', () => clients.delete(socket));
      socket.on('message', (data) => {
        const subscription = parseSubscription(data);
        if (!subscription) {
          socket.send(JSON.stringify({ type: 'error', message: 'Unknown message' }));
          return;
        }
        const { topics, intervalMs } = subscription;
        const added = [...topics].filter((topic) => !client.topics.has(topic));
        for (const topic of client.topics) {
          if (!topics.has(topic)) client.sent.delete(topic);
        }
        client.topics = topics;
        if (intervalMs !== undefined) {
          const everyTicks = Math.max(1, Math.round(intervalMs / tickMs));
          if (everyTicks !== client.everyTicks) {
            // A new pace starts now rather than when the old one would have;
            // figures sent just below count as its first.
            const sentNow = added.some((topic) => EVERY_TICK.includes(topic));
            client.due = tick + (sentNow ? everyTicks : 0);
          }
          client.everyTicks = everyTicks;
        }
        // New listeners get the current state at once instead of on the next change.
        for (const topic of added) void publish(topic, [socket]);
      });
      socket.send(
        JSON.stringify({ type: 'hello', apiVersion: API_VERSION, topics: [...TOPICS] }),
      );
    },
  );
}
