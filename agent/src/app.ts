import swagger from '@fastify/swagger';
import websocket from '@fastify/websocket';
import Fastify, { type FastifyInstance } from 'fastify';

import type { CommandRunner } from './adapters/command.ts';
import type { DockerTransport } from './adapters/docker.ts';
import type { FileSource } from './adapters/file-source.ts';
import type { Audit } from './core/audit.ts';
import { registerAuth } from './core/auth.ts';
import type { DeviceRegistry } from './core/devices.ts';
import { handleErrors } from './core/http.ts';
import type { Pairing } from './core/pairing.ts';
import type { TlsIdentity } from './core/tls.ts';
import { registerCapabilities } from './features/capabilities.ts';
import { registerDocker, type ContainerStatsMonitor } from './features/docker.ts';
import { registerEvents } from './features/events.ts';
import { registerHardware } from './features/hardware.ts';
import { registerNotifications } from './features/notifications.ts';
import { registerPairing } from './features/pairing.ts';
import { registerStorage } from './features/storage.ts';
import { registerSystem, type SystemMonitor } from './features/system.ts';
import { registerVms, type VmStatsMonitor } from './features/vms.ts';
import type { Virsh } from './adapters/libvirt.ts';
import { createNotificationReader } from './adapters/notifications.ts';
import { AGENT_VERSION } from './version.ts';

const MAX_BODY_BYTES = 1024 * 1024;
const MAX_MESSAGE_BYTES = 4 * 1024;
const REQUEST_TIMEOUT_MS = 30 * 1000;

export interface AppDeps {
  readonly source: FileSource;
  readonly commands: CommandRunner;
  readonly monitor: SystemMonitor;
  readonly docker: DockerTransport;
  readonly containerStats: ContainerStatsMonitor;
  readonly virsh: Virsh;
  readonly vmStats: VmStatsMonitor;
  readonly devices: DeviceRegistry;
  readonly pairing: Pairing;
  readonly audit: Audit;
  readonly tls: TlsIdentity;
  readonly now?: (() => number) | undefined;
  /** Live channel period; tests shorten it. */
  readonly eventTickMs?: number | undefined;
}

export async function buildApp(deps: AppDeps): Promise<FastifyInstance> {
  const { key, cert } = deps.tls;
  const app = Fastify({
    bodyLimit: MAX_BODY_BYTES,
    requestTimeout: REQUEST_TIMEOUT_MS,
    https: { key, cert, minVersion: 'TLSv1.3' },
  }) as unknown as FastifyInstance;

  handleErrors(app);
  await app.register(swagger, {
    openapi: {
      openapi: '3.1.0',
      info: { title: 'Unraid agent', version: AGENT_VERSION },
      components: {
        securitySchemes: {
          device: { type: 'http', scheme: 'bearer' },
          pairing: { type: 'http', scheme: 'pairing' },
        },
      },
    },
  });
  await app.register(websocket, { options: { maxPayload: MAX_MESSAGE_BYTES } });
  registerAuth(app, deps);
  registerCapabilities(app, deps);
  registerPairing(app, deps);
  registerSystem(app, deps.monitor);
  registerHardware(app, deps);
  const notifications = createNotificationReader(deps.source);
  registerNotifications(app, notifications);
  registerStorage(app, deps);
  registerDocker(app, deps);
  registerVms(app, deps);
  registerEvents(app, {
    devices: deps.devices,
    source: deps.source,
    monitor: deps.monitor,
    docker: deps.docker,
    containerStats: deps.containerStats,
    virsh: deps.virsh,
    vmStats: deps.vmStats,
    notifications,
    tickMs: deps.eventTickMs,
  });
  return app;
}
