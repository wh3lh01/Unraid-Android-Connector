import type { FileSource } from './file-source.ts';

/** Reads a short file, or null when it is missing or unreadable. */
async function maybe(source: FileSource, path: string): Promise<string | null> {
  try {
    return (await source.readText(path)).trim() || null;
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Temperatures

export type SensorKind = 'cpu' | 'board' | 'gpu' | 'other';

export interface Sensor {
  /** The driver, e.g. `coretemp` or `nct6798`. */
  readonly chip: string;
  readonly kind: SensorKind;
  readonly label: string;
  /** Relative to the source root, e.g. `/sys/class/hwmon/hwmon1/temp1_input`. */
  readonly path: string;
}

export interface Temperature {
  readonly chip: string;
  readonly kind: SensorKind;
  readonly label: string;
  readonly celsius: number;
}

const HWMON = '/sys/class/hwmon';
const MAX_SENSORS = 64;

/** Disks report their own temperature through emhttp, so their sensors are left out. */
const DISK_CHIPS = /^(nvme|drivetemp)$/;

function kindOf(chip: string): SensorKind {
  if (/^(coretemp|k10temp|k8temp|zenpower|cpu_thermal|via_cputemp)$/.test(chip)) return 'cpu';
  if (/^(amdgpu|radeon|nouveau|i915|xe)$/.test(chip)) return 'gpu';
  if (/^(nct|it8|w83|f71|asus|gigabyte|dell|thinkpad|acpitz|pch_)/.test(chip)) return 'board';
  return 'other';
}

/** Every temperature sensor the kernel exposes, once; they do not come and go. */
export async function findSensors(source: FileSource): Promise<Sensor[]> {
  let monitors: string[];
  try {
    monitors = (await source.listDir(HWMON)).filter((name) => /^hwmon\d+$/.test(name));
  } catch {
    return [];
  }
  monitors.sort((a, b) => Number(a.slice(5)) - Number(b.slice(5)));
  const sensors: Sensor[] = [];
  for (const monitor of monitors) {
    const dir = `${HWMON}/${monitor}`;
    const chip = await maybe(source, `${dir}/name`);
    if (!chip || DISK_CHIPS.test(chip)) continue;
    let files: string[];
    try {
      files = await source.listDir(dir);
    } catch {
      continue;
    }
    const inputs = files
      .map((name) => /^temp(\d+)_input$/.exec(name)?.[1])
      .filter((index): index is string => index !== undefined)
      .sort((a, b) => Number(a) - Number(b));
    for (const index of inputs) {
      const label = (await maybe(source, `${dir}/temp${index}_label`)) ?? `temp${index}`;
      sensors.push({ chip, kind: kindOf(chip), label, path: `${dir}/temp${index}_input` });
      if (sensors.length >= MAX_SENSORS) return sensors;
    }
  }
  return sensors;
}

/**
 * The sensors' readings; ones that are not plausible (unconnected inputs
 * read 0, -128 or 127) are left out.
 */
export async function readTemperatures(
  source: FileSource,
  sensors: readonly Sensor[],
): Promise<Temperature[]> {
  const readings = await Promise.all(sensors.map((sensor) => maybe(source, sensor.path)));
  const temperatures: Temperature[] = [];
  sensors.forEach(({ chip, kind, label }, index) => {
    const raw = readings[index];
    if (!raw || !/^-?\d+$/.test(raw)) return;
    const celsius = Math.round(Number(raw) / 100) / 10;
    if (celsius > 0 && celsius < 125) temperatures.push({ chip, kind, label, celsius });
  });
  return temperatures;
}

// ---------------------------------------------------------------------------
// Memory by user

const ARCSTATS = '/proc/spl/kstat/zfs/arcstats';

/** The ZFS cache's size, or null without ZFS. */
export async function readZfsArcBytes(source: FileSource): Promise<number | null> {
  const text = await maybe(source, ARCSTATS);
  const match = text && /^size\s+\d+\s+(\d+)$/m.exec(text);
  return match ? Number(match[1]) : null;
}

/**
 * Memory a group of processes holds for itself, page cache left out (that is
 * counted as cache). Under cgroup v2 it is `anon`; under v1 `total_rss`.
 */
async function groupBytes(source: FileSource, groups: readonly string[]): Promise<number | null> {
  for (const group of groups) {
    for (const [path, key] of [
      [`/sys/fs/cgroup/${group}/memory.stat`, 'anon'],
      [`/sys/fs/cgroup/memory/${group}/memory.stat`, 'total_rss'],
    ] as const) {
      const text = await maybe(source, path);
      const match = text && new RegExp(`^${key} (\\d+)$`, 'm').exec(text);
      if (match) return Number(match[1]);
    }
  }
  return null;
}

/** Containers, with Docker's cgroupfs driver as Unraid runs it. */
export const readDockerBytes = (source: FileSource) => groupBytes(source, ['docker']);

/** VMs, under libvirt's machine partition. */
export const readVmBytes = (source: FileSource) =>
  groupBytes(source, ['machine', 'machine.slice']);

// ---------------------------------------------------------------------------
// The machine

export interface Machine {
  readonly hostname: string | null;
  readonly kernel: string | null;
  readonly boardVendor: string | null;
  readonly boardName: string | null;
  readonly biosVersion: string | null;
  readonly biosDate: string | null;
  /** The highest clock the CPU reaches, in MHz. */
  readonly cpuMaxMhz: number | null;
  readonly cpuMinMhz: number | null;
  /** The maker and model of the whole machine, as its firmware names them. */
  readonly systemVendor: string | null;
  readonly systemName: string | null;
  /** The caches one core sees, in KiB; L3 is usually shared by all of them. */
  readonly cacheKiB: CpuCaches;
  /** An IOMMU is on, so devices can be passed through to VMs. */
  readonly iommu: boolean;
}

export interface CpuCaches {
  l1d: number | null;
  l1i: number | null;
  l2: number | null;
  l3: number | null;
}

const CACHE_DIR = '/sys/devices/system/cpu/cpu0/cache';
const UNITS: Record<string, number> = { K: 1, M: 1024, G: 1024 * 1024 };

/** `32K`, `16384K` or `1M`, as sysfs writes cache sizes. */
function kib(size: string | null): number | null {
  const match = /^(\d+)([KMG])$/.exec(size ?? '');
  return match ? Number(match[1]) * UNITS[match[2]!]! : null;
}

function cacheKey(level: string | null, type: string | null): keyof CpuCaches | null {
  if (level === '1') return type === 'Data' ? 'l1d' : type === 'Instruction' ? 'l1i' : null;
  return level === '2' ? 'l2' : level === '3' ? 'l3' : null;
}

async function readCaches(source: FileSource): Promise<CpuCaches> {
  const caches: CpuCaches = { l1d: null, l1i: null, l2: null, l3: null };
  const entries = await source.listDir(CACHE_DIR).catch(() => []);
  await Promise.all(
    entries
      .filter((entry) => /^index\d{1,2}$/.test(entry))
      .map(async (entry) => {
        const [level, type, size] = await Promise.all(
          ['level', 'type', 'size'].map((name) => maybe(source, `${CACHE_DIR}/${entry}/${name}`)),
        );
        const key = cacheKey(level ?? null, type ?? null);
        if (key) caches[key] = kib(size ?? null);
      }),
  );
  return caches;
}

const mhzOf = (khz: string | null) =>
  khz && /^\d+$/.test(khz) ? Math.round(Number(khz) / 1000) : null;

/** What a board's firmware writes when the maker filled nothing in. */
const PLACEHOLDER =
  /^(to be filled|default string|system (manufacturer|product name)|not (specified|applicable)|o\.?e\.?m)/i;

const named = (value: string | null) => (value && !PLACEHOLDER.test(value) ? value : null);

/** Never the serial numbers: only the files anyone on the server may read. */
export async function readMachine(source: FileSource): Promise<Machine> {
  const [texts, cacheKiB, iommu] = await Promise.all([
    Promise.all(
      [
        '/proc/sys/kernel/hostname',
        '/proc/sys/kernel/osrelease',
        '/sys/class/dmi/id/board_vendor',
        '/sys/class/dmi/id/board_name',
        '/sys/class/dmi/id/bios_version',
        '/sys/class/dmi/id/bios_date',
        '/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq',
        '/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_min_freq',
        '/sys/class/dmi/id/sys_vendor',
        '/sys/class/dmi/id/product_name',
      ].map((path) => maybe(source, path)),
    ),
    readCaches(source),
    // One entry per IOMMU unit; none at all when it is off.
    source.listDir('/sys/class/iommu').then(
      (entries) => entries.length > 0,
      () => false,
    ),
  ]);
  const text = (index: number) => texts[index] ?? null;
  return {
    hostname: text(0),
    kernel: text(1),
    boardVendor: named(text(2)),
    boardName: named(text(3)),
    biosVersion: text(4),
    biosDate: text(5),
    cpuMaxMhz: mhzOf(text(6)),
    cpuMinMhz: mhzOf(text(7)),
    systemVendor: named(text(8)),
    systemName: named(text(9)),
    cacheKiB,
    iommu,
  };
}
