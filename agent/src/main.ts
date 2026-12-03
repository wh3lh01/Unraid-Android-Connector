import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';

import { createCommandRunner, createFixtureRunner } from './adapters/command.ts';
import { createSocketTransport } from './adapters/docker.ts';
import { createFixtureDocker } from './adapters/docker-fixture.ts';
import { createFileSource } from './adapters/file-source.ts';
import { createVirsh } from './adapters/libvirt.ts';
import { createFixtureVirsh } from './adapters/libvirt-fixture.ts';
import { createVmStatsMonitor } from './features/vms.ts';
import { buildAdmin, listenAdmin } from './admin.ts';
import { buildApp } from './app.ts';
import { loadConfig } from './config.ts';
import { createAudit } from './core/audit.ts';
import { loadDevices } from './core/devices.ts';
import { createPairing } from './core/pairing.ts';
import { loadTlsIdentity } from './core/tls.ts';
import { createContainerStatsMonitor } from './features/docker.ts';
import { createSystemMonitor } from './features/system.ts';

const config = loadConfig(process.argv.slice(2));
await mkdir(config.stateDir, { recursive: true, mode: 0o700 });

const tls = await loadTlsIdentity(config.stateDir);
const devices = await loadDevices(config.stateDir);
const pairing = createPairing();
const audit = createAudit(config.stateDir);

const source = createFileSource(config.rootDir);
// Off-server (a fixture root), programs are stand-ins read from that tree too.
const onServer = config.rootDir === resolve('/');
const commands = onServer ? createCommandRunner() : createFixtureRunner(config.rootDir);
const docker = onServer
  ? createSocketTransport(config.dockerSocket)
  : createFixtureDocker(config.rootDir);
const containerStats = createContainerStatsMonitor(docker, source);
const virsh = onServer ? createVirsh(commands) : createFixtureVirsh(config.rootDir);
const vmStats = createVmStatsMonitor(virsh);
const monitor = createSystemMonitor(source);
// The first reading is the baseline for CPU use and network rates.
await monitor.snapshot().catch(() => {});

const app = await buildApp({
  source,
  commands,
  monitor,
  docker,
  containerStats,
  virsh,
  vmStats,
  devices,
  pairing,
  audit,
  tls,
});
const admin = buildAdmin({
  devices,
  pairing,
  audit,
  fingerprint: tls.fingerprint,
  port: config.port,
});

// The port first: a second agent stops here, before touching the admin socket.
console.log(`Listening on ${await app.listen({ host: config.host, port: config.port })}`);
await listenAdmin(admin, config.adminSocket);
console.log(`Certificate SHA-256 ${tls.fingerprint}`);

for (const signal of ['SIGINT', 'SIGTERM'] as const) {
  process.once(signal, () => void Promise.all([app.close(), admin.close()]));
}
