import type { FastifyInstance } from 'fastify';
import { Type, type TSchema } from 'typebox';

import type { CommandRunner } from '../adapters/command.ts';
import { readArrayState, readDisks } from '../adapters/emhttp.ts';
import type { FileSource } from '../adapters/file-source.ts';
import { readSmart, SMART_DEVICE, type SmartReport } from '../adapters/smart.ts';
import { ERROR_RESPONSES, HttpError } from '../core/http.ts';

const Nullable = <T extends TSchema>(schema: T) => Type.Union([schema, Type.Null()]);

export const ArrayStatus = Type.Object({
  version: Nullable(Type.String()),
  mdState: Type.String(),
  fsState: Nullable(Type.String()),
  parity: Type.Object({
    action: Nullable(Type.String()),
    status: Type.Enum(['idle', 'running', 'paused'], { type: 'string' }),
    positionBytes: Type.Integer(),
    sizeBytes: Type.Integer(),
    progressPercent: Nullable(Type.Number()),
    speedBytesPerSecond: Nullable(Type.Integer()),
    remainingSeconds: Nullable(Type.Integer()),
  }),
  lastParityCheck: Type.Object({
    startedAt: Nullable(Type.String({ format: 'date-time' })),
    finishedAt: Nullable(Type.String({ format: 'date-time' })),
    errors: Nullable(Type.Integer()),
    exitCode: Nullable(Type.Integer()),
  }),
});

export const DiskInfo = Type.Object({
  slot: Type.String(),
  id: Type.String(),
  device: Nullable(Type.String()),
  type: Nullable(Type.String()),
  status: Nullable(Type.String()),
  transport: Nullable(Type.String()),
  rotational: Nullable(Type.Boolean()),
  sizeBytes: Nullable(Type.Integer()),
  spunDown: Type.Boolean(),
  temperatureCelsius: Nullable(Type.Integer()),
  errors: Nullable(Type.Integer()),
  filesystem: Nullable(
    Type.Object({
      type: Type.String(),
      status: Nullable(Type.String()),
      sizeBytes: Type.Integer(),
      usedBytes: Type.Integer(),
      freeBytes: Type.Integer(),
    }),
  ),
});

export const DiskList = Type.Array(DiskInfo);

const SmartBody = Type.Object({
  slot: Type.String(),
  /**
   * `skipped`: emhttp says the disk is asleep, so smartctl was not run.
   * `standby`: smartctl found it asleep and left it so.
   * `unsupported`: no SMART over this link (the USB boot device, for one).
   */
  state: Type.Enum(['ok', 'skipped', 'standby', 'unavailable', 'unsupported'], {
    type: 'string',
  }),
  checkedAt: Type.String({ format: 'date-time' }),
  passed: Nullable(Type.Boolean()),
  exitCode: Nullable(Type.Integer()),
  exitFlags: Type.Array(Type.String()),
  temperatureCelsius: Nullable(Type.Number()),
  powerOnHours: Nullable(Type.Number()),
  attributes: Type.Array(
    Type.Object({
      id: Type.Integer(),
      name: Type.String(),
      value: Nullable(Type.Number()),
      worst: Nullable(Type.Number()),
      threshold: Nullable(Type.Number()),
      raw: Type.String(),
      failed: Nullable(Type.String()),
    }),
  ),
  nvme: Nullable(
    Type.Object({
      criticalWarning: Nullable(Type.Number()),
      percentageUsed: Nullable(Type.Number()),
      mediaErrors: Nullable(Type.Number()),
    }),
  ),
});

type SmartBody = {
  slot: string;
  state: 'ok' | 'skipped' | 'standby' | 'unavailable' | 'unsupported';
  checkedAt: string;
} & Omit<SmartReport, 'state' | 'exitCode'> & { exitCode: number | null };

/** One smartctl run per disk per minute, however many devices ask. */
const SMART_CACHE_MS = 60 * 1000;

function notRun(slot: string, state: 'skipped' | 'unsupported', now: number): SmartBody {
  return {
    slot,
    state,
    checkedAt: new Date(now).toISOString(),
    passed: null,
    exitCode: null,
    exitFlags: [],
    temperatureCelsius: null,
    powerOnHours: null,
    attributes: [],
    nvme: null,
  };
}

export interface StorageDeps {
  readonly source: FileSource;
  readonly commands: CommandRunner;
  readonly now?: (() => number) | undefined;
}

export function registerStorage(
  app: FastifyInstance,
  { source, commands, now = Date.now }: StorageDeps,
): void {
  const smartCache = new Map<string, { at: number; report: Promise<SmartBody> }>();

  app.get(
    '/v1/array',
    {
      schema: {
        operationId: 'getArray',
        summary: 'Array state and parity operation, read from emhttp',
        security: [{ device: [] }],
        response: { 200: { description: 'Array status', ...ArrayStatus }, ...ERROR_RESPONSES },
      },
    },
    () => readArrayState(source),
  );

  app.get(
    '/v1/disks',
    {
      schema: {
        operationId: 'getDisks',
        summary: 'Array, pool and boot devices, read from emhttp without waking any',
        security: [{ device: [] }],
        response: { 200: { description: 'Disks', ...DiskList }, ...ERROR_RESPONSES },
      },
    },
    () => readDisks(source),
  );

  app.get<{ Params: { slot: string } }>(
    '/v1/disks/:slot/smart',
    {
      schema: {
        operationId: 'getDiskSmart',
        summary: 'SMART health of one disk; never wakes a sleeping disk',
        security: [{ device: [] }],
        params: Type.Object({ slot: Type.String({ pattern: '^[A-Za-z0-9_-]{1,32}$' }) }),
        response: {
          200: { description: 'SMART report', ...SmartBody },
          404: { ...ERROR_RESPONSES[401], description: 'No such disk' },
          503: { ...ERROR_RESPONSES[401], description: 'smartctl could not be run' },
          ...ERROR_RESPONSES,
        },
      },
    },
    async ({ params: { slot } }) => {
      const disk = (await readDisks(source)).find((candidate) => candidate.slot === slot);
      if (!disk) throw new HttpError(404, 'No such disk');
      const at = now();
      if (disk.spunDown) return notRun(slot, 'skipped', at);
      if (!disk.device || !SMART_DEVICE.test(disk.device) || disk.transport === 'usb') {
        return notRun(slot, 'unsupported', at);
      }
      const cached = smartCache.get(disk.device);
      if (cached && at - cached.at < SMART_CACHE_MS) return cached.report;

      const report = readSmart(commands, disk.device).then(
        (smart): SmartBody => ({ ...smart, slot, checkedAt: new Date(at).toISOString() }),
      );
      smartCache.set(disk.device, { at, report });
      try {
        return await report;
      } catch (error) {
        smartCache.delete(disk.device);
        console.error('smartctl failed:', error);
        throw new HttpError(503, 'SMART is unavailable');
      }
    },
  );
}
