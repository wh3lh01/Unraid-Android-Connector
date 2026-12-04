import { readFile } from 'node:fs/promises';
import { join } from 'node:path';

import type { Virsh } from './libvirt.ts';

interface FixtureDomain {
  uuid: string;
  name: string;
  /** `virDomainState` number. */
  state: number;
  autostart: boolean;
  vcpus: number;
  memoryKiB: number;
  cpuNs: number;
  /** Added to `cpu.time` on every running sample. */
  cpuNsPerCall?: number;
  /** `start` fails, as with a passed-through device that is missing. */
  refuseStart?: boolean;
  /** Unraid's `<vmtemplate>` element; absent for a VM made outside the VM manager. */
  metadata?: string;
  /** The namespace it was saved under; `http://unraid` as Unraid 7 saves it. */
  metadataUri?: string;
}

const AFTER: Record<string, number> = {
  start: 1,
  shutdown: 5,
  reboot: 1,
  suspend: 3,
  resume: 1,
  destroy: 5,
};

/**
 * Off-server stand-in for virsh, read from `<root>/_libvirt/domains.json` and
 * answering in virsh's own text formats. Actions change the state in memory
 * (a shutdown completes at once). Without the file libvirt is "not running".
 */
export function createFixtureVirsh(rootDir: string): Virsh {
  // One load shared by concurrent calls: two loads would give two copies of
  // the domains, and the CPU counter could step forward on the one dropped.
  let domains: Promise<FixtureDomain[]> | null = null;

  function load(): Promise<FixtureDomain[]> {
    domains ??= readFile(join(rootDir, '_libvirt', 'domains.json'), 'utf8').then(
      (text) => JSON.parse(text) as FixtureDomain[],
    );
    return domains;
  }

  const ok = (stdout: string) => ({ exitCode: 0, stdout });

  function stats(domain: FixtureDomain): string {
    const running = domain.state === 1 || domain.state === 3;
    if (running && domain.state === 1) domain.cpuNs += domain.cpuNsPerCall ?? 0;
    return [
      `Domain: '${domain.name}'`,
      `  state.state=${domain.state}`,
      '  state.reason=1',
      ...(running ? [`  cpu.time=${domain.cpuNs}`, `  balloon.current=${domain.memoryKiB}`] : []),
      `  balloon.maximum=${domain.memoryKiB}`,
      `  vcpu.current=${domain.vcpus}`,
      `  vcpu.maximum=${domain.vcpus}`,
      ...(running ? ['  vcpu.0.state=1', '  vcpu.0.time=123'] : []),
      '',
    ].join('\n');
  }

  return {
    async run(args) {
      let list: FixtureDomain[];
      try {
        list = await load();
      } catch {
        return { exitCode: 1, stdout: '' };
      }
      const [command, ...rest] = args;
      if (command === 'list' && rest.includes('--autostart')) {
        return ok(`${list.filter((d) => d.autostart).map((d) => d.uuid).join('\n')}\n\n`);
      }
      if (command === 'list') return ok(`${list.map((d) => `${d.uuid} ${d.name}`).join('\n')}\n\n`);
      if (command === 'domstats') {
        const shown = rest.includes('--list-running') ? list.filter((d) => d.state === 1) : list;
        return ok(shown.map(stats).join('\n'));
      }
      const target = rest[0] === '--domain' ? rest[1] : undefined;
      const domain = list.find((d) => d.uuid === target);
      if (command === 'metadata') {
        if (!domain?.metadata || rest[2] !== '--uri') return { exitCode: 1, stdout: '' };
        // As virsh does: asked for another namespace, it prints nothing and exits 0.
        const asked = rest[3] === (domain.metadataUri ?? 'http://unraid');
        return ok(asked ? `${domain.metadata}\n` : '\n');
      }
      const next = command ? AFTER[command] : undefined;
      if (!domain || next === undefined) return { exitCode: 1, stdout: '' };
      if (command === 'start' && domain.refuseStart) return { exitCode: 1, stdout: '' };
      domain.state = next;
      return ok(`Domain '${domain.name}' changed\n`);
    },
  };
}
