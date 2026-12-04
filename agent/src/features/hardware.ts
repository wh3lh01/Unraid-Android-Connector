import type { FastifyInstance } from 'fastify';
import { Type, type Static } from 'typebox';

import type { FileSource } from '../adapters/file-source.ts';
import { readMachine } from '../adapters/hardware.ts';
import { parseIni } from '../adapters/ini.ts';
import { readCpuInfo, readMemoryInfo } from '../adapters/proc.ts';
import { ERROR_RESPONSES } from '../core/http.ts';

const Text = Type.Union([Type.String(), Type.Null()]);

export const Hardware = Type.Object({
  /** As Unraid names the server, else the host name. */
  name: Text,
  unraidVersion: Text,
  kernel: Text,
  cpu: Type.Object({
    model: Text,
    sockets: Type.Integer(),
    cores: Type.Integer(),
    threads: Type.Integer(),
    maxMhz: Type.Union([Type.Integer(), Type.Null()]),
    /** Logical CPU numbers per physical core, as Unraid pairs them. */
    coreThreads: Type.Array(Type.Array(Type.Integer())),
  }),
  board: Type.Object({
    vendor: Text,
    name: Text,
    biosVersion: Text,
    biosDate: Text,
  }),
  memory: Type.Object({ totalBytes: Type.Integer() }),
});

export type Hardware = Static<typeof Hardware>;

/** None of this changes while the server runs; a minute is plenty. */
const KEEP_MS = 60 * 1000;

async function readHardware(source: FileSource): Promise<Hardware> {
  const [cpu, memory, machine, unraid] = await Promise.all([
    readCpuInfo(source),
    readMemoryInfo(source),
    readMachine(source),
    source.readText('/var/local/emhttp/var.ini').then(
      (text) => parseIni(text).get(''),
      () => undefined,
    ),
  ]);
  return {
    name: unraid?.get('NAME') || machine.hostname,
    unraidVersion: unraid?.get('version') || null,
    kernel: machine.kernel,
    cpu: {
      model: cpu.model,
      sockets: cpu.sockets,
      cores: cpu.coreThreads.length,
      threads: cpu.coreThreads.reduce((sum, threads) => sum + threads.length, 0),
      maxMhz: machine.cpuMaxMhz,
      coreThreads: cpu.coreThreads.map((threads) => [...threads]),
    },
    board: {
      vendor: machine.boardVendor,
      name: machine.boardName,
      biosVersion: machine.biosVersion,
      biosDate: machine.biosDate,
    },
    memory: { totalBytes: memory.totalBytes },
  };
}

export function registerHardware(
  app: FastifyInstance,
  { source, now = Date.now }: { source: FileSource; now?: (() => number) | undefined },
): void {
  let kept: { at: number; hardware: Promise<Hardware> } | null = null;

  app.get(
    '/v1/hardware',
    {
      schema: {
        operationId: 'getHardware',
        summary: 'The server: name, versions, CPU and its cores, motherboard, memory',
        security: [{ device: [] }],
        response: { 200: { description: 'Hardware', ...Hardware }, ...ERROR_RESPONSES },
      },
    },
    () => {
      const at = now();
      if (!kept || at - kept.at >= KEEP_MS) {
        const hardware = readHardware(source);
        kept = { at, hardware };
        // A failed read is not kept: the next request tries again.
        hardware.catch(() => {
          if (kept?.hardware === hardware) kept = null;
        });
      }
      return kept.hardware;
    },
  );
}
