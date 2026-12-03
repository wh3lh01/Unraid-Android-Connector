import { randomUUID } from 'node:crypto';
import { open, rename, stat } from 'node:fs/promises';
import { join } from 'node:path';

import { createQueue } from './files.ts';

const MAX_BYTES = 1024 * 1024;

export interface Audit {
  /** Records the start. Rejects if it cannot be written: the action must not run. */
  start(actor: string, action: string): Promise<(outcome: string) => Promise<void>>;
  /** Runs `task` between its start and its result. */
  run<T>(actor: string, action: string, task: () => Promise<T>): Promise<T>;
}

export function createAudit(stateDir: string): Audit {
  const path = join(stateDir, 'audit.log');
  const enqueue = createQueue();

  async function append(entry: object): Promise<void> {
    const size = await stat(path).then(
      (stats) => stats.size,
      () => 0,
    );
    if (size >= MAX_BYTES) await rename(path, `${path}.1`);
    const file = await open(path, 'a', 0o600);
    try {
      await file.writeFile(`${JSON.stringify(entry)}\n`);
      await file.sync();
    } finally {
      await file.close();
    }
  }

  const write = (id: string, phase: 'start' | 'result', fields: object) =>
    enqueue(() => append({ at: new Date().toISOString(), id, phase, ...fields }));

  const audit: Audit = {
    async start(actor, action) {
      const id = randomUUID();
      await write(id, 'start', { actor, action });
      return (outcome) => write(id, 'result', { actor, action, outcome });
    },
    async run(actor, action, task) {
      const finish = await audit.start(actor, action);
      let outcome = 'error';
      try {
        const result = await task();
        outcome = 'ok';
        return result;
      } finally {
        await finish(outcome).catch((error: unknown) => console.error('Audit failed:', error));
      }
    },
  };
  return audit;
}
