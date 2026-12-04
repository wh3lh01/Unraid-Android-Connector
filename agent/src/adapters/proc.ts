import { InvalidSourceError, type FileSource } from './file-source.ts';

export interface LoadAverage {
  readonly one: number;
  readonly five: number;
  readonly fifteen: number;
}

export interface MemoryInfo {
  readonly totalBytes: number;
  readonly availableBytes: number;
  /** Not used at all. */
  readonly freeBytes: number;
  /** Page cache and reclaimable kernel memory, which give way when needed. */
  readonly cacheBytes: number;
}

/** Cumulative time in clock ticks: all of it, and the idle part. */
export interface Ticks {
  readonly total: number;
  readonly idle: number;
}

/** Cumulative CPU time since boot, over every core and per logical CPU. */
export interface CpuTimes extends Ticks {
  readonly cores: number;
  /** By logical CPU number. */
  readonly threads: readonly Ticks[];
}

/** Cumulative bytes per network interface since boot. */
export interface InterfaceCounters {
  readonly name: string;
  readonly rxBytes: number;
  readonly txBytes: number;
}

export async function readLoadAverage(source: FileSource): Promise<LoadAverage> {
  const text = await source.readText('/proc/loadavg');
  const match = /^([\d.]+) ([\d.]+) ([\d.]+) /.exec(text);
  if (!match) throw new InvalidSourceError('/proc/loadavg');
  return { one: Number(match[1]), five: Number(match[2]), fifteen: Number(match[3]) };
}

export async function readMemoryInfo(source: FileSource): Promise<MemoryInfo> {
  const text = await source.readText('/proc/meminfo');
  const bytes = (key: string): number => {
    const match = new RegExp(`^${key}:\\s+(\\d+) kB$`, 'm').exec(text);
    if (!match) throw new InvalidSourceError(`/proc/meminfo ${key}`);
    return Number(match[1]) * 1024;
  };
  /** Absent on some kernels; counted as none. */
  const optional = (key: string): number => {
    const match = new RegExp(`^${key}:\\s+(\\d+) kB$`, 'm').exec(text);
    return match ? Number(match[1]) * 1024 : 0;
  };
  // Shared memory sits in Cached but cannot be dropped, so it is not cache.
  const cache =
    optional('Buffers') + optional('Cached') + optional('SReclaimable') - optional('Shmem');
  return {
    totalBytes: bytes('MemTotal'),
    availableBytes: bytes('MemAvailable'),
    freeBytes: optional('MemFree'),
    cacheBytes: Math.max(0, cache),
  };
}

export async function readUptimeSeconds(source: FileSource): Promise<number> {
  const match = /^([\d.]+) /.exec(await source.readText('/proc/uptime'));
  if (!match) throw new InvalidSourceError('/proc/uptime');
  return Math.floor(Number(match[1]));
}

/** user nice system idle iowait irq softirq steal; guest time is already in user. */
function ticksOf(fields: string): Ticks {
  const ticks = fields.trim().split(/ +/).slice(0, 8).map(Number);
  return {
    total: ticks.reduce((sum, value) => sum + value, 0),
    idle: (ticks[3] ?? 0) + (ticks[4] ?? 0),
  };
}

export async function readCpuTimes(source: FileSource): Promise<CpuTimes> {
  const text = await source.readText('/proc/stat');
  const match = /^cpu ((?: +\d+){4,})$/m.exec(text);
  if (!match?.[1]) throw new InvalidSourceError('/proc/stat');
  const threads: Ticks[] = [];
  for (const [, number, fields] of text.matchAll(/^cpu(\d+)((?: +\d+){4,})$/gm)) {
    threads[Number(number)] = ticksOf(fields!);
  }
  const cores = text.match(/^cpu\d+ /gm)?.length ?? 0;
  if (cores === 0) throw new InvalidSourceError('/proc/stat cores');
  // An offline CPU has no line; it counts as never busy.
  return {
    ...ticksOf(match[1]),
    cores,
    threads: Array.from(threads, (ticks) => ticks ?? { total: 0, idle: 0 }),
  };
}

export interface CpuInfo {
  readonly model: string | null;
  /** The average current clock over every logical CPU. */
  readonly mhz: number | null;
  /** Logical CPU numbers per physical core, so siblings show side by side. */
  readonly coreThreads: readonly (readonly number[])[];
  readonly sockets: number;
  /** Hardware virtualization the CPU offers, from its flags. */
  readonly virtualization: 'VT-x' | 'AMD-V' | null;
}

export async function readCpuInfo(source: FileSource): Promise<CpuInfo> {
  const text = await source.readText('/proc/cpuinfo');
  let model: string | null = null;
  const clocks: number[] = [];
  const cores = new Map<string, number[]>();
  const sockets = new Set<string>();
  let flags = '';
  for (const block of text.split(/\n\s*\n/)) {
    const field = (key: string) => new RegExp(`^${key}\\s*:\\s*(.*)$`, 'm').exec(block)?.[1];
    const processor = field('processor');
    if (processor === undefined || !/^\d+$/.test(processor)) continue;
    model ??= field('model name')?.replace(/\s+/g, ' ').trim() || null;
    flags ||= ` ${field('flags') ?? ''} `;
    const mhz = Number(field('cpu MHz'));
    if (Number.isFinite(mhz) && mhz > 0) clocks.push(mhz);
    const socket = field('physical id') ?? '0';
    sockets.add(socket);
    const core = `${socket}:${field('core id') ?? processor}`;
    cores.set(core, [...(cores.get(core) ?? []), Number(processor)]);
  }
  if (cores.size === 0) throw new InvalidSourceError('/proc/cpuinfo');
  return {
    model,
    mhz: clocks.length
      ? Math.round(clocks.reduce((sum, value) => sum + value, 0) / clocks.length)
      : null,
    coreThreads: [...cores.values()].sort((a, b) => a[0]! - b[0]!),
    sockets: sockets.size,
    virtualization: flags.includes(' vmx ') ? 'VT-x' : flags.includes(' svm ') ? 'AMD-V' : null,
  };
}

/** Loopback and the virtual links of containers, VMs and VPNs. */
const VIRTUAL_INTERFACE = /^(lo|veth|vnet|virbr|docker|br-|shim-|vhost|tun|tap|wg|tailscale)/;

export async function readNetworkCounters(
  source: FileSource,
): Promise<readonly InterfaceCounters[]> {
  const text = await source.readText('/proc/net/dev');
  const interfaces: InterfaceCounters[] = [];
  for (const line of text.split('\n')) {
    const match = /^\s*([^:\s]+):\s*(\d+)(?:\s+\d+){7}\s+(\d+)/.exec(line);
    if (!match?.[1] || VIRTUAL_INTERFACE.test(match[1])) continue;
    interfaces.push({ name: match[1], rxBytes: Number(match[2]), txBytes: Number(match[3]) });
  }
  if (!text.includes('Receive')) throw new InvalidSourceError('/proc/net/dev');
  // A member of a bond or bridge repeats its master's traffic (eth1 under bond0
  // under br0). Only the top of each stack is shown, as the WebUI does.
  const enslaved = await Promise.all(
    interfaces.map(({ name }) =>
      source.readText(`/sys/class/net/${name}/master/uevent`).then(
        () => true,
        () => false,
      ),
    ),
  );
  return interfaces.filter((_, index) => !enslaved[index]);
}
