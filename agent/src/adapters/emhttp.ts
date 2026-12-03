import { InvalidSourceError, type FileSource } from './file-source.ts';
import { parseIni, type IniSection } from './ini.ts';

const VAR_INI = '/var/local/emhttp/var.ini';
const DISKS_INI = '/var/local/emhttp/disks.ini';

/** emhttp counts sizes in 1 KiB blocks. */
const KIB = 1024;

export interface ParityOperation {
  /** As emhttp names it, for example `check P`. */
  readonly action: string | null;
  readonly status: 'idle' | 'running' | 'paused';
  readonly positionBytes: number;
  readonly sizeBytes: number;
  readonly progressPercent: number | null;
  readonly speedBytesPerSecond: number | null;
  readonly remainingSeconds: number | null;
}

export interface LastParityCheck {
  readonly startedAt: string | null;
  readonly finishedAt: string | null;
  readonly errors: number | null;
  /** 0 when it finished; anything else means it was cancelled or failed. */
  readonly exitCode: number | null;
}

export interface ArrayState {
  readonly version: string | null;
  readonly mdState: string;
  readonly fsState: string | null;
  readonly parity: ParityOperation;
  readonly lastParityCheck: LastParityCheck;
}

export interface Filesystem {
  readonly type: string;
  readonly status: string | null;
  readonly sizeBytes: number;
  readonly usedBytes: number;
  readonly freeBytes: number;
}

export interface Disk {
  readonly slot: string;
  readonly id: string;
  readonly device: string | null;
  /** Parity, Data, Cache (every pool) or Flash. */
  readonly type: string | null;
  readonly status: string | null;
  readonly transport: string | null;
  readonly rotational: boolean | null;
  readonly sizeBytes: number | null;
  /** As emhttp tracks it; nothing here asks the disk, which would wake it. */
  readonly spunDown: boolean;
  /** Null while the disk is spun down; emhttp then reports `*`. */
  readonly temperatureCelsius: number | null;
  readonly errors: number | null;
  readonly filesystem: Filesystem | null;
}

function integer(values: IniSection | undefined, key: string): number | null {
  const value = values?.get(key) ?? '';
  return /^-?\d+$/.test(value) ? Number(value) : null;
}

function text(values: IniSection | undefined, key: string): string | null {
  return values?.get(key) || null;
}

function isoFromEpoch(seconds: number | null): string | null {
  return seconds ? new Date(seconds * 1000).toISOString() : null;
}

function parityOperation(values: IniSection | undefined): ParityOperation {
  const position = integer(values, 'mdResyncPos') ?? 0;
  const size = integer(values, 'mdResyncSize') ?? 0;
  const dt = integer(values, 'mdResyncDt') ?? 0;
  const db = integer(values, 'mdResyncDb') ?? 0;
  // mdResync is the active size and drops to 0 on pause. Without it, a paused
  // check is told apart by its rate window, which stays empty.
  const active = integer(values, 'mdResync');
  const status = position <= 0 ? 'idle' : (active ?? dt) > 0 ? 'running' : 'paused';
  const speed = status === 'running' && dt > 0 ? (db / dt) * KIB : null;
  const remaining = size - position;
  return {
    action: status === 'idle' ? null : text(values, 'mdResyncAction'),
    status,
    positionBytes: position * KIB,
    sizeBytes: size * KIB,
    progressPercent:
      status === 'idle' || size <= 0 ? null : Math.round((position / size) * 1000) / 10,
    speedBytesPerSecond: speed === null ? null : Math.round(speed),
    remainingSeconds: speed ? Math.round((remaining * KIB) / speed) : null,
  };
}

export async function readArrayState(source: FileSource): Promise<ArrayState> {
  const values = parseIni(await source.readText(VAR_INI)).get('');
  const mdState = values?.get('mdState');
  if (!mdState) throw new InvalidSourceError(VAR_INI);
  return {
    version: text(values, 'version'),
    mdState,
    fsState: text(values, 'fsState'),
    parity: parityOperation(values),
    lastParityCheck: {
      startedAt: isoFromEpoch(integer(values, 'sbSynced')),
      finishedAt: isoFromEpoch(integer(values, 'sbSynced2')),
      errors: integer(values, 'sbSyncErrs'),
      exitCode: integer(values, 'sbSyncExit'),
    },
  };
}

function filesystem(values: IniSection): Filesystem | null {
  const type = text(values, 'fsType');
  const size = integer(values, 'fsSize');
  if (!type || !size) return null; // unformatted, or a member of a multi-disk pool
  return {
    type,
    status: text(values, 'fsStatus'),
    sizeBytes: size * KIB,
    usedBytes: (integer(values, 'fsUsed') ?? 0) * KIB,
    freeBytes: (integer(values, 'fsFree') ?? 0) * KIB,
  };
}

/** Reads emhttp's cached state, so it never touches (or wakes) a disk. */
export async function readDisks(source: FileSource): Promise<readonly Disk[]> {
  const sections = parseIni(await source.readText(DISKS_INI));
  const disks: Disk[] = [];
  for (const [slot, values] of sections) {
    const id = values.get('id');
    if (slot === '' || !id) continue; // empty array slot
    const rotational = values.get('rotational');
    const size = integer(values, 'size');
    disks.push({
      slot,
      id,
      device: text(values, 'device'),
      type: text(values, 'type'),
      status: text(values, 'status'),
      transport: text(values, 'transport'),
      rotational: rotational === '1' ? true : rotational === '0' ? false : null,
      sizeBytes: size === null ? null : size * KIB,
      spunDown: values.get('spundown') === '1',
      temperatureCelsius: integer(values, 'temp'),
      errors: integer(values, 'numErrors'),
      filesystem: filesystem(values),
    });
  }
  // Every server has at least the boot device; none means the format changed.
  if (disks.length === 0) throw new InvalidSourceError(DISKS_INI);
  return disks;
}
