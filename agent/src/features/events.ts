import type { FastifyInstance } from 'fastify';
import type { WebSocket } from 'ws';

import { listContainers, type DockerTransport } from '../adapters/docker.ts';
import { readArrayState, readDisks } from '../adapters/emhttp.ts';
import type { FileSource } from '../adapters/file-source.ts';
import type { DeviceRegistry } from '../core/devices.ts';
import { ERROR_RESPONSES } from '../core/http.ts';
import { API_VERSION } from '../version.ts';
import { listVms, type Virsh } from '../adapters/libvirt.ts';
import type { ContainerStatsMonitor } from './docker.ts';
import type { VmStatsMonitor } from './vms.ts';
import type { SystemMonitor } from './system.ts';

const HEARTBEAT_MS = 30 * 1000;
/**
 * Figures that move (system, container stats) every tick; state (array, disks,
 * containers) every few ticks, and only on change.
 */
const TICK_MS = 2 * 1000;
const STATE_EVERY_TICKS = 3;

export const TOPICS = [
  'system',
  'array',
  'disks',
  'containers',
  'containerStats',
  'vms',
  'vmStats',
] as const;
type Topic = (typeof TOPICS)[number];
const EVERY_TICK: readonly Topic[] = ['system', 'containerStats', 'vmStats'];

interface Client {
  readonly deviceId: string;
  alive: boolean;
  topics: ReadonlySet<Topic>;
  /** What this client last received per topic, so unchanged state is not resent. */
  readonly sent: Map<Topic, string>;
}

export interface EventsDeps {
  readonly devices: DeviceRegistry;
  readonly source: FileSource;
  readonly monitor: SystemMonitor;
  readonly docker: DockerTransport;
  readonly containerStats: ContainerStatsMonitor;
  readonly virsh: Virsh;
  readonly vmStats: VmStatsMonitor;
  readonly tickMs?: number | undefined;
}

/** `{"type":"subscribe","topics":[…]}` replaces the client's topics. */
function parseSubscription(data: unknown): Set<Topic> | null {
  try {
    const message = JSON.parse(String(data)) as { type?: unknown; topics?: unknown };
    if (message.type !== 'subscribe' || !Array.isArray(message.topics)) return null;
    const topics = new Set<Topic>();
    for (const topic of message.topics) {
      if (!TOPICS.includes(topic as Topic)) return null;
      topics.add(topic as Topic);
    }
    return topics;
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
    tickMs = TICK_MS,
  }: EventsDeps,
): void {
  const clients = new Map<WebSocket, Client>();
  let tick = 0;
  let busy = false;

  const read: Record<Topic, () => Promise<unknown>> = {
    system: () => monitor.snapshot(),
    array: () => readArrayState(source),
    disks: () => readDisks(source),
    containers: () => listContainers(docker, source),
    containerStats: () => containerStats.sample(),
    vms: () => listVms(virsh),
    vmStats: () => vmStats.sample(),
  };

  function listeners(topic: Topic): WebSocket[] {
    return [...clients].filter(([, client]) => client.topics.has(topic)).map(([socket]) => socket);
  }

  /** Sends the topic to `only`, or to every listener that has not seen it yet. */
  async function publish(topic: Topic, only?: WebSocket): Promise<void> {
    const targets = only ? [only] : listeners(topic);
    if (targets.length === 0) return;
    let message: string;
    try {
      message = JSON.stringify({ type: topic, data: await read[topic]() });
    } catch (error) {
      console.error(`Event ${topic} failed:`, error);
      return;
    }
    for (const socket of targets) {
      const client = clients.get(socket);
      if (!client?.topics.has(topic)) continue; // gone, or unsubscribed meanwhile
      if (!EVERY_TICK.includes(topic) && client.sent.get(topic) === message) continue;
      client.sent.set(topic, message);
      socket.send(message);
    }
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
    if (busy) return; // a slow read must not pile up behind itself
    busy = true;
    const state = tick++ % STATE_EVERY_TICKS === 0;
    const topics = state ? TOPICS : EVERY_TICK;
    // Nobody has asked for stats in a while: drop the readings they come from.
    containerStats.releaseIfIdle();
    vmStats.releaseIfIdle();
    void Promise.all(topics.map((topic) => publish(topic))).finally(() => (busy = false));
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
          'containerStats, vms and vmStats',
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
      };
      clients.set(socket, client);
      socket.on('pong', () => (client.alive = true));
      socket.on('error', () => socket.terminate());
      socket.on('close', () => clients.delete(socket));
      socket.on('message', (data) => {
        const topics = parseSubscription(data);
        if (!topics) {
          socket.send(JSON.stringify({ type: 'error', message: 'Unknown message' }));
          return;
        }
        const added = [...topics].filter((topic) => !client.topics.has(topic));
        for (const topic of client.topics) {
          if (!topics.has(topic)) client.sent.delete(topic);
        }
        client.topics = topics;
        // New listeners get the current state at once instead of on the next change.
        for (const topic of added) void publish(topic, socket);
      });
      socket.send(
        JSON.stringify({ type: 'hello', apiVersion: API_VERSION, topics: [...TOPICS] }),
      );
    },
  );
}
