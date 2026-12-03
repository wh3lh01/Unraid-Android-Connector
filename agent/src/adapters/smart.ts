import type { CommandRunner } from './command.ts';

const SMARTCTL = '/usr/sbin/smartctl';
const TIMEOUT_MS = 15 * 1000;

/** Block devices only: no paths, no options smuggled in as a device name. */
export const SMART_DEVICE = /^(sd[a-z]{1,2}|nvme\d{1,2}n\d{1,2})$/;

/** smartctl's exit status is a bit mask; these are its documented bits. */
const EXIT_BITS = [
  'commandLine',
  'openFailedOrStandby',
  'commandFailed',
  'diskFailing',
  'prefailAttributeFailing',
  'attributeFailedBefore',
  'errorLogHasErrors',
  'selfTestLogHasErrors',
] as const;

export type SmartExitFlag = (typeof EXIT_BITS)[number];

export interface SmartAttribute {
  readonly id: number;
  readonly name: string;
  readonly value: number | null;
  readonly worst: number | null;
  readonly threshold: number | null;
  readonly raw: string;
  /** `now` or `past` when the value reached its threshold; null otherwise. */
  readonly failed: string | null;
}

export interface SmartReport {
  /**
   * `standby`: the disk was asleep and smartctl left it so.
   * `unavailable`: smartctl could not read the disk at all.
   */
  readonly state: 'ok' | 'standby' | 'unavailable';
  readonly passed: boolean | null;
  readonly exitCode: number;
  readonly exitFlags: readonly SmartExitFlag[];
  readonly temperatureCelsius: number | null;
  readonly powerOnHours: number | null;
  readonly attributes: readonly SmartAttribute[];
  readonly nvme: {
    readonly criticalWarning: number | null;
    readonly percentageUsed: number | null;
    readonly mediaErrors: number | null;
  } | null;
}

type Json = Record<string, unknown>;

function object(value: unknown): Json | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as Json)
    : null;
}

function number(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

function exitFlags(exitCode: number): SmartExitFlag[] {
  return EXIT_BITS.filter((_, bit) => (exitCode & (1 << bit)) !== 0);
}

function attributes(json: Json): SmartAttribute[] {
  const table = object(json['ata_smart_attributes'])?.['table'];
  if (!Array.isArray(table)) return [];
  return table.flatMap((entry): SmartAttribute[] => {
    const row = object(entry);
    const id = number(row?.['id']);
    if (!row || id === null) return [];
    const raw = object(row['raw']);
    const failed = row['when_failed'];
    return [
      {
        id,
        name: typeof row['name'] === 'string' ? row['name'] : String(id),
        value: number(row['value']),
        worst: number(row['worst']),
        threshold: number(row['thresh']),
        raw: typeof raw?.['string'] === 'string' ? raw['string'] : String(raw?.['value'] ?? ''),
        failed: typeof failed === 'string' && failed !== '' ? failed : null,
      },
    ];
  });
}

/** Parses `smartctl -j` output; tolerant, since fields vary by drive. */
export function parseSmart(exitCode: number, stdout: string): SmartReport {
  let json: Json = {};
  try {
    json = object(JSON.parse(stdout)) ?? {};
  } catch {
    // Some failures print nothing useful; the exit code still says what happened.
  }
  const flags = exitFlags(exitCode);
  const status = object(json['smart_status']);
  const passed = typeof status?.['passed'] === 'boolean' ? status['passed'] : null;
  const health = object(json['nvme_smart_health_information_log']);
  const asleep = flags.includes('openFailedOrStandby') && passed === null;
  const standbyText = JSON.stringify(json['smartctl'] ?? '').toLowerCase();
  return {
    state: asleep ? (standbyText.includes('standby') ? 'standby' : 'unavailable') : 'ok',
    passed,
    exitCode,
    exitFlags: flags,
    temperatureCelsius: number(object(json['temperature'])?.['current']),
    powerOnHours: number(object(json['power_on_time'])?.['hours']),
    attributes: attributes(json),
    nvme: health
      ? {
          criticalWarning: number(health['critical_warning']),
          percentageUsed: number(health['percentage_used']),
          mediaErrors: number(health['media_errors']),
        }
      : null,
  };
}

/**
 * `-n standby` makes smartctl give up on a sleeping disk instead of waking it.
 * The caller still checks emhttp first and skips disks it knows are asleep.
 */
export async function readSmart(commands: CommandRunner, device: string): Promise<SmartReport> {
  if (!SMART_DEVICE.test(device)) throw new Error(`Refusing device name ${device}`);
  const { exitCode, stdout } = await commands.run(
    SMARTCTL,
    ['-n', 'standby', '-H', '-A', '-j', `/dev/${device}`],
    TIMEOUT_MS,
  );
  return parseSmart(exitCode, stdout);
}
