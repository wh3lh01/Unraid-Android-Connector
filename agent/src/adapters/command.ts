import { execFile } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { basename, join } from 'node:path';

export interface CommandResult {
  readonly exitCode: number;
  readonly stdout: string;
}

/**
 * Runs a fixed program with arguments and a timeout, never through a shell.
 * A non-zero exit is a result, not an error: smartctl reports through it.
 */
export interface CommandRunner {
  run(file: string, args: readonly string[], timeoutMs: number): Promise<CommandResult>;
}

const MAX_OUTPUT_BYTES = 1024 * 1024;

export function createCommandRunner(): CommandRunner {
  return {
    run: (file, args, timeoutMs) =>
      new Promise((resolve, reject) => {
        execFile(
          file,
          [...args],
          { shell: false, timeout: timeoutMs, maxBuffer: MAX_OUTPUT_BYTES, windowsHide: true },
          (error, stdout) => {
            const code = (error as { code?: unknown } | null)?.code;
            if (!error) resolve({ exitCode: 0, stdout });
            else if (typeof code === 'number' && !error.killed) resolve({ exitCode: code, stdout });
            else reject(error);
          },
        );
      }),
  };
}

/**
 * Off-server stand-in. `<root>/_commands/<program>/<last argument>.json` holds
 * `{ "exitCode": n, "stdout": … }`; a missing file means the program is absent.
 */
export function createFixtureRunner(rootDir: string): CommandRunner {
  return {
    async run(file, args) {
      const target = basename(args.at(-1) ?? '');
      const path = join(rootDir, '_commands', basename(file), `${target}.json`);
      const { exitCode, stdout } = JSON.parse(await readFile(path, 'utf8')) as {
        exitCode: number;
        stdout: unknown;
      };
      return { exitCode, stdout: typeof stdout === 'string' ? stdout : JSON.stringify(stdout) };
    },
  };
}
