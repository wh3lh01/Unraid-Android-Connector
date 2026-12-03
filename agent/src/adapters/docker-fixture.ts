import { readFile } from 'node:fs/promises';
import { join } from 'node:path';

import { DockerUnavailableError, type DockerResponse, type DockerTransport } from './docker.ts';

type Json = Record<string, unknown>;

/**
 * Off-server stand-in for the Docker engine, read from `<root>/_docker`:
 *
 * - `containers.json`: what `GET /containers/json?all=1` returns. An entry may
 *   carry `"_Tty": true`, which only the inspect answer uses.
 * - `logs/<name>.log`: `stdout|<line>` or `stderr|<line>` per line.
 * - `stats/<name>.json`: a one-shot stats answer. Its `_perCall` counters are
 *   added once per call, so rates between two calls are known.
 *
 * Start, stop and restart change the state in memory. Without `_docker` the
 * engine is unreachable, as when Docker is disabled.
 */
export function createFixtureDocker(rootDir: string): DockerTransport {
  const dir = join(rootDir, '_docker');
  // One load shared by concurrent calls, so every call changes the same copy.
  let containers: Promise<Json[]> | null = null;
  const statsCalls = new Map<string, number>();

  function load(): Promise<Json[]> {
    containers ??= readFile(join(dir, 'containers.json'), 'utf8').then(
      (text) => JSON.parse(text) as Json[],
      (error: unknown) => {
        const code = (error as { code?: string }).code;
        throw new DockerUnavailableError('connect ENOENT /var/run/docker.sock', code);
      },
    );
    return containers;
  }

  const answer = (status: number, body: unknown = ''): DockerResponse => ({
    status,
    body: Buffer.from(typeof body === 'string' ? body : JSON.stringify(body)),
    truncated: false,
  });
  const nameOf = (entry: Json) => String((entry.Names as string[])[0]).replace(/^\//, '');
  const find = (list: Json[], key: string) =>
    list.find((entry) => nameOf(entry) === key || String(entry.Id).startsWith(key));
  const notFound = (key: string) => answer(404, { message: `No such container: ${key}` });

  function frames(text: string, tty: boolean): Buffer {
    const parts: Buffer[] = [];
    for (const line of text.split('\n')) {
      const match = /^(stdout|stderr)\|(.*)$/.exec(line);
      if (!match) continue;
      const payload = Buffer.from(`${match[2]}\n`);
      if (tty) {
        parts.push(payload);
        continue;
      }
      const header = Buffer.alloc(8);
      header[0] = match[1] === 'stderr' ? 2 : 1;
      header.writeUInt32BE(payload.length, 4);
      parts.push(header, payload);
    }
    return Buffer.concat(parts);
  }

  return {
    async request(method, path, { maxBytes }) {
      const list = await load();
      const url = new URL(path, 'http://docker');
      const parts = url.pathname.split('/').filter(Boolean).map(decodeURIComponent);

      if (method === 'GET' && url.pathname === '/_ping') return answer(200, 'OK');
      if (method === 'GET' && url.pathname === '/containers/json') return answer(200, list);
      if (parts[0] !== 'containers' || parts.length !== 3) return answer(404, { message: 'page not found' });

      const [, key, verb] = parts as [string, string, string];
      const entry = find(list, key);
      if (!entry) return notFound(key);
      const name = nameOf(entry);

      if (method === 'POST') {
        const running = entry.State === 'running';
        if (verb === 'start' && running) return answer(304);
        if (verb === 'stop' && !running) return answer(304);
        if (verb === 'start' || verb === 'restart') {
          entry.State = 'running';
          entry.Status = 'Up Less than a second';
        } else if (verb === 'stop') {
          entry.State = 'exited';
          entry.Status = 'Exited (0) Less than a second ago';
        } else {
          return answer(404, { message: 'page not found' });
        }
        return answer(204);
      }

      if (verb === 'json') {
        return answer(200, { Id: entry.Id, Name: `/${name}`, Config: { Tty: entry._Tty === true } });
      }
      if (verb === 'logs') {
        const text = await readFile(join(dir, 'logs', `${name}.log`), 'utf8').catch(() => '');
        const tail = Number(url.searchParams.get('tail') ?? 'all');
        const lines = text.split('\n').filter((line) => line.length > 0);
        const kept = Number.isInteger(tail) ? lines.slice(-tail) : lines;
        const body = frames(kept.join('\n'), entry._Tty === true);
        return body.length > maxBytes
          ? { status: 200, body: body.subarray(0, maxBytes), truncated: true }
          : { status: 200, body, truncated: false };
      }
      if (verb === 'stats') {
        if (entry.State !== 'running') {
          return answer(200, { read: '0001-01-01T00:00:00Z', cpu_stats: {}, memory_stats: {} });
        }
        const stats = JSON.parse(
          await readFile(join(dir, 'stats', `${name}.json`), 'utf8'),
        ) as Json & { _perCall?: Record<string, number> };
        const calls = (statsCalls.get(name) ?? 0) + 1;
        statsCalls.set(name, calls);
        const step = stats._perCall ?? {};
        const cpu = stats.cpu_stats as { cpu_usage: Json; system_cpu_usage: number };
        cpu.cpu_usage.total_usage = Number(cpu.cpu_usage.total_usage) + calls * (step.cpuNs ?? 0);
        cpu.system_cpu_usage += calls * (step.systemNs ?? 0);
        for (const network of Object.values((stats.networks ?? {}) as Record<string, Json>)) {
          network.rx_bytes = Number(network.rx_bytes) + calls * (step.rxBytes ?? 0);
          network.tx_bytes = Number(network.tx_bytes) + calls * (step.txBytes ?? 0);
        }
        delete stats._perCall;
        return answer(200, stats);
      }
      return answer(404, { message: 'page not found' });
    },
  };
}
