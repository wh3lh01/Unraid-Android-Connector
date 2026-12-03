import { InvalidSourceError, type FileSource } from './file-source.ts';

export interface LoadAverage {
  readonly one: number;
  readonly five: number;
  readonly fifteen: number;
}

export interface MemoryInfo {
  readonly totalBytes: number;
  readonly availableBytes: number;
}

/** Cumulative CPU time since boot, in clock ticks, over every core. */
export interface CpuTimes {
  readonly total: number;
  readonly idle: number;
  readonly cores: number;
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
  return { totalBytes: bytes('MemTotal'), availableBytes: bytes('MemAvailable') };
}

export async function readUptimeSeconds(source: FileSource): Promise<number> {
  const match = /^([\d.]+) /.exec(await source.readText('/proc/uptime'));
  if (!match) throw new InvalidSourceError('/proc/uptime');
  return Math.floor(Number(match[1]));
}

export async function readCpuTimes(source: FileSource): Promise<CpuTimes> {
  const text = await source.readText('/proc/stat');
  const match = /^cpu ((?: +\d+){4,})$/m.exec(text);
  if (!match?.[1]) throw new InvalidSourceError('/proc/stat');
  // user nice system idle iowait irq softirq steal; guest time is already in user.
  const ticks = match[1].trim().split(/ +/).slice(0, 8).map(Number);
  const idle = (ticks[3] ?? 0) + (ticks[4] ?? 0);
  const cores = text.match(/^cpu\d+ /gm)?.length ?? 0;
  if (cores === 0) throw new InvalidSourceError('/proc/stat cores');
  return { total: ticks.reduce((sum, value) => sum + value, 0), idle, cores };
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
