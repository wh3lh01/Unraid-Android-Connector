import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { createFixtureRunner } from '../src/adapters/command.ts';
import { createFileSource } from '../src/adapters/file-source.ts';
import { buildApp } from '../src/app.ts';
import { createAudit } from '../src/core/audit.ts';
import { loadDevices } from '../src/core/devices.ts';
import { createPairing } from '../src/core/pairing.ts';
import { loadTlsIdentity } from '../src/core/tls.ts';
import { createSystemMonitor } from '../src/features/system.ts';
import { createFixtureDocker } from '../src/adapters/docker-fixture.ts';
import { createContainerStatsMonitor } from '../src/features/docker.ts';
import { createFixtureVirsh } from '../src/adapters/libvirt-fixture.ts';
import { createVmStatsMonitor } from '../src/features/vms.ts';

const target = new URL('../../contract/openapi.json', import.meta.url);
const stateDir = mkdtempSync(join(tmpdir(), 'unraid-agent-'));
try {
  // Only the routes matter here; nothing is read or run.
  const source = createFileSource(stateDir);
  const docker = createFixtureDocker(stateDir);
  const virsh = createFixtureVirsh(stateDir);
  const app = await buildApp({
    source,
    commands: createFixtureRunner(stateDir),
    monitor: createSystemMonitor(source),
    docker,
    containerStats: createContainerStatsMonitor(docker, source),
    virsh,
    vmStats: createVmStatsMonitor(virsh),
    devices: await loadDevices(stateDir),
    pairing: createPairing(),
    audit: createAudit(stateDir),
    tls: await loadTlsIdentity(stateDir),
  });
  await app.ready();
  mkdirSync(new URL('.', target), { recursive: true });
  writeFileSync(target, `${JSON.stringify(app.swagger(), null, 2)}\n`);
  await app.close();
} finally {
  rmSync(stateDir, { recursive: true });
}
