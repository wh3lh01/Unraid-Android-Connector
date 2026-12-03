import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { onTestFinished } from 'vitest';

import type { CommandRunner } from '../src/adapters/command.ts';
import type { DockerTransport } from '../src/adapters/docker.ts';
import { createFixtureDocker } from '../src/adapters/docker-fixture.ts';
import { createContainerStatsMonitor } from '../src/features/docker.ts';
import type { Virsh } from '../src/adapters/libvirt.ts';
import { createFixtureVirsh } from '../src/adapters/libvirt-fixture.ts';
import { createVmStatsMonitor } from '../src/features/vms.ts';
import type { FileSource } from '../src/adapters/file-source.ts';
import { buildAdmin } from '../src/admin.ts';
import { buildApp } from '../src/app.ts';
import { createAudit } from '../src/core/audit.ts';
import { loadDevices } from '../src/core/devices.ts';
import { createPairing } from '../src/core/pairing.ts';
import { loadTlsIdentity } from '../src/core/tls.ts';
import { createSystemMonitor } from '../src/features/system.ts';

/** Windows may still hold a file the audit log was writing a moment ago. */
const removeDir = (dir: string) => rm(dir, { recursive: true, maxRetries: 10, retryDelay: 50 });

export async function createStateDir(): Promise<string> {
  const dir = await mkdtemp(join(tmpdir(), 'unraid-agent-'));
  onTestFinished(() => removeDir(dir));
  return dir;
}

/** Fails loudly: a test that did not plan on running a program must not. */
export const noCommands: CommandRunner = {
  run: (file) => Promise.reject(new Error(`Unexpected command ${file}`)),
};

export const FIXTURE_ROOT = fileURLToPath(new URL('./fixtures/unraid-7', import.meta.url));

export interface HarnessOptions {
  readonly commands?: CommandRunner | undefined;
  /** Defaults to a fresh fixture engine, so actions in one test stay there. */
  readonly docker?: DockerTransport | undefined;
  /** Defaults to a fresh fixture virsh, so actions in one test stay there. */
  readonly virsh?: Virsh | undefined;
  readonly now?: (() => number) | undefined;
  readonly eventTickMs?: number | undefined;
}

/** The agent on a temporary state directory, closed when the test ends. */
export async function createHarness(source: FileSource, options: HarnessOptions = {}) {
  // Removed only after the agent closed, so nothing is still writing into it.
  const stateDir = await mkdtemp(join(tmpdir(), 'unraid-agent-'));
  const tls = await loadTlsIdentity(stateDir);
  const devices = await loadDevices(stateDir);
  const pairing = createPairing();
  const audit = createAudit(stateDir);
  const monitor = createSystemMonitor(source, options.now);
  const docker = options.docker ?? createFixtureDocker(FIXTURE_ROOT);
  const containerStats = createContainerStatsMonitor(docker, source, options.now);
  const virsh = options.virsh ?? createFixtureVirsh(FIXTURE_ROOT);
  const vmStats = createVmStatsMonitor(virsh, options.now);
  const app = await buildApp({
    source,
    commands: options.commands ?? noCommands,
    monitor,
    docker,
    containerStats,
    virsh,
    vmStats,
    devices,
    pairing,
    audit,
    tls,
    now: options.now,
    eventTickMs: options.eventTickMs,
  });
  const admin = buildAdmin({ devices, pairing, audit, fingerprint: tls.fingerprint, port: 8750 });
  onTestFinished(async () => {
    await app.close();
    await admin.close();
    await removeDir(stateDir);
  });
  return {
    app,
    admin,
    devices,
    pairing,
    audit,
    tls,
    stateDir,
    monitor,
    docker,
    containerStats,
    virsh,
    vmStats,
  };
}
