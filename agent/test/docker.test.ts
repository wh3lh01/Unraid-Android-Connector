import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, onTestFinished, test } from 'vitest';
import { WebSocket } from 'ws';

import {
  createSocketTransport,
  DockerUnavailableError,
  listContainers,
  parseLogStream,
  readAutostart,
  resolveWebUi,
  type DockerTransport,
} from '../src/adapters/docker.ts';
import { createFixtureDocker } from '../src/adapters/docker-fixture.ts';
import { createFileSource, type FileSource } from '../src/adapters/file-source.ts';
import { createContainerStatsMonitor } from '../src/features/docker.ts';
import { createHarness, FIXTURE_ROOT } from './harness.ts';

const fixtures = createFileSource(FIXTURE_ROOT);
const bearer = (token: string) => ({ authorization: `Bearer ${token}` });
const unavailable: DockerTransport = {
  request: () => Promise.reject(new DockerUnavailableError('connect ENOENT', 'ENOENT')),
};

function frame(stream: 1 | 2, text: string): Buffer {
  const payload = Buffer.from(text);
  const header = Buffer.alloc(8);
  header[0] = stream;
  header.writeUInt32BE(payload.length, 4);
  return Buffer.concat([header, payload]);
}

async function readAudit(stateDir: string) {
  const text = await readFile(join(stateDir, 'audit.log'), 'utf8');
  return text
    .trim()
    .split('\n')
    .map((line) => JSON.parse(line) as Record<string, string>);
}

describe('docker adapter', () => {
  test('lists containers sorted, with Unraid details and nothing secret', async () => {
    const containers = await listContainers(createFixtureDocker(FIXTURE_ROOT), fixtures);
    expect(containers.map((container) => container.name)).toEqual([
      'backup-job',
      'nginx-proxy',
      'plex',
      'postgres',
      'terminal-app',
      'Unsafe-Links',
    ]);
    const nginx = containers[1]!;
    expect(nginx).toEqual({
      id: 'b2c3d4e5f607',
      name: 'nginx-proxy',
      image: 'nginx:1.27',
      state: 'running',
      status: 'Up 2 days',
      health: null,
      createdAt: new Date(1795900000 * 1000).toISOString(),
      network: 'bridge',
      // The IPv4 and IPv6 copies of port 80 are one mapping.
      ports: [
        { privatePort: 80, publicPort: 8080, protocol: 'tcp' },
        { privatePort: 443, publicPort: 8443, protocol: 'tcp' },
        { privatePort: 9000, publicPort: null, protocol: 'tcp' },
      ],
      webUi: 'http://[IP]:8080/',
      iconUrl: 'https://example.com/icons/nginx.png',
      autostart: true,
      managed: true,
    });
    expect(containers[2]).toMatchObject({ health: 'healthy', webUi: 'http://[IP]:32400/web' });
    expect(containers[3]).toMatchObject({ health: 'unhealthy', iconUrl: null, webUi: null });
    expect(containers[4]).toMatchObject({ health: 'starting', autostart: false });
    expect(containers[5]).toMatchObject({ state: 'created', iconUrl: null, webUi: null, managed: false });

    const served = JSON.stringify(containers);
    expect(served).not.toContain('EXAMPLE-SECRET-NOT-SERVED');
    expect(served).not.toContain('/mnt/user/appdata');
  });

  test('autostart: missing file means none, unreadable means unknown', async () => {
    const failing = (code: string): FileSource => ({
      readText: () => Promise.reject(Object.assign(new Error(code), { code })),
      listDir: () => Promise.reject(Object.assign(new Error(code), { code })),
      readBytes: () => Promise.reject(Object.assign(new Error(code), { code })),
    });
    expect(await readAutostart(failing('ENOENT'))).toEqual(new Set());
    expect(await readAutostart(failing('EACCES'))).toBeNull();
  });

  test('WebUI ports resolve to the published port, or stay as they are', () => {
    const ports = [{ privatePort: 8080, publicPort: 18080, protocol: 'tcp' }];
    expect(resolveWebUi('http://[IP]:[PORT:8080]/admin', ports)).toBe('http://[IP]:18080/admin');
    expect(resolveWebUi('https://[IP]:[PORT:9443]', ports)).toBe('https://[IP]:9443');
    expect(resolveWebUi('ftp://[IP]', ports)).toBeNull();
    expect(resolveWebUi('', ports)).toBeNull();
  });

  test('log frames keep their stream, lose colours, and a cut frame is dropped', () => {
    const body = Buffer.concat([
      frame(1, '2026-12-02T08:00:00.123456789Z \x1b[32mstarted\x1b[0m\n'),
      frame(2, '2026-12-02T08:00:01.000000000Z oops\r\n'),
      frame(1, 'no timestamp\n'),
      frame(1, 'cut off here').subarray(0, 10),
    ]);
    expect(parseLogStream(body, false)).toEqual([
      { stream: 'stdout', at: '2026-12-02T08:00:00.123Z', text: 'started' },
      { stream: 'stderr', at: '2026-12-02T08:00:01.000Z', text: 'oops' },
      { stream: 'stdout', at: null, text: 'no timestamp' },
    ]);
    expect(parseLogStream(Buffer.from('2026-12-02T08:00:00Z a\nb\n'), true)).toEqual([
      { stream: 'stdout', at: '2026-12-02T08:00:00.000Z', text: 'a' },
      { stream: 'stdout', at: null, text: 'b' },
    ]);
  });
});

describe('socket transport', () => {
  async function engine(handler: Parameters<typeof createServer>[1]) {
    const path =
      process.platform === 'win32'
        ? `\\\\.\\pipe\\unraid-docker-${randomUUID()}`
        : join(tmpdir(), `docker-${randomUUID()}.sock`);
    const server = createServer(handler);
    await new Promise<void>((resolve) => server.listen(path, resolve));
    onTestFinished(() => new Promise<void>((resolve) => server.close(() => resolve())));
    return createSocketTransport(path);
  }

  test('speaks HTTP over the socket and caps what it reads', async () => {
    const docker = await engine((request, response) => {
      if (request.url === '/big') response.end('x'.repeat(100_000));
      else response.end(JSON.stringify({ method: request.method, url: request.url }));
    });
    const small = await docker.request('POST', '/containers/a/stop?t=10', {
      timeoutMs: 2000,
      maxBytes: 1024,
    });
    expect(small.status).toBe(200);
    expect(JSON.parse(small.body.toString())).toEqual({ method: 'POST', url: '/containers/a/stop?t=10' });
    expect(small.truncated).toBe(false);

    const big = await docker.request('GET', '/big', { timeoutMs: 2000, maxBytes: 1000 });
    expect(big.truncated).toBe(true);
    expect(big.body).toHaveLength(1000);
  });

  test('no engine listening is "unavailable"', async () => {
    const docker = createSocketTransport(
      process.platform === 'win32' ? '\\\\.\\pipe\\no-such-docker' : '/nonexistent/docker.sock',
    );
    await expect(
      docker.request('GET', '/_ping', { timeoutMs: 1000, maxBytes: 10 }),
    ).rejects.toBeInstanceOf(DockerUnavailableError);
  });

  test('an engine that does not answer times out', async () => {
    const docker = await engine(() => {});
    await expect(
      docker.request('GET', '/_ping', { timeoutMs: 100, maxBytes: 10 }),
    ).rejects.toBeInstanceOf(DockerUnavailableError);
  });
});

describe('container stats', () => {
  test('rates need two readings; stopped containers are left out', async () => {
    let clock = 0;
    const docker = createFixtureDocker(FIXTURE_ROOT);
    const monitor = createContainerStatsMonitor(docker, fixtures, () => clock);
    const first = await monitor.sample();
    expect(first.map((stats) => stats.name)).toEqual(['nginx-proxy', 'plex', 'postgres', 'terminal-app']);
    expect(first[0]).toMatchObject({ cpuPercent: null, rxBytesPerSecond: null, memoryBytes: 1_000_000_000 });

    clock = 2000;
    const second = await monitor.sample();
    expect(second[0]).toEqual({
      name: 'nginx-proxy',
      cpuPercent: 25,
      memoryBytes: 1_000_000_000,
      memoryLimitBytes: 135_000_000_000,
      rxBytesPerSecond: 125_000,
      txBytesPerSecond: 62_500,
      readBytesPerSecond: 0,
      writeBytesPerSecond: 0,
    });
    expect(second[1]).toMatchObject({ name: 'plex', cpuPercent: 80, rxBytesPerSecond: 0 });
    expect(second[2]).toMatchObject({ name: 'postgres', cpuPercent: 0 });

    // Within a second every caller shares the same reading.
    clock = 2500;
    expect(await monitor.sample()).toBe(second);

    // Idle for less than the limit: the readings stay.
    clock = 11_000;
    monitor.releaseIfIdle();
    clock = 12_000;
    expect((await monitor.sample())[0]?.cpuPercent).not.toBeNull();

    clock = 22_000;
    monitor.releaseIfIdle();
    clock = 24_000;
    expect((await monitor.sample())[0]?.cpuPercent).toBeNull();
  });

  test('REST readers keep rates while no socket listens', async () => {
    const { app, devices } = await createHarness(fixtures, { eventTickMs: 10 });
    await app.ready();
    const { token } = await devices.add('Phone', 'viewer');
    const ask = () => app.inject({ url: '/v1/containers/stats', headers: bearer(token) });
    await ask();
    await new Promise((resolve) => setTimeout(resolve, 1100));
    const nginx = (await ask()).json().find((s: { name: string }) => s.name === 'nginx-proxy');
    expect(nginx.cpuPercent).toBe(25);
  });
});

describe('docker http', () => {
  async function setup(options: { docker?: DockerTransport } = {}) {
    const harness = await createHarness(fixtures, options);
    const viewer = (await harness.devices.add('Viewer', 'viewer')).token;
    const operator = (await harness.devices.add('Operator', 'operator')).token;
    return { ...harness, viewer, operator };
  }

  test('a viewer can list; without a token nothing', async () => {
    const { app, viewer } = await setup();
    expect((await app.inject({ url: '/v1/containers' })).statusCode).toBe(401);
    const response = await app.inject({ url: '/v1/containers', headers: bearer(viewer) });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toHaveLength(6);
    expect(response.body).not.toContain('EXAMPLE-SECRET-NOT-SERVED');
    const stats = await app.inject({ url: '/v1/containers/stats', headers: bearer(viewer) });
    expect(stats.statusCode).toBe(200);
  });

  test('Docker not running is a 503, not a crash', async () => {
    const { app, viewer } = await setup({ docker: unavailable });
    const response = await app.inject({ url: '/v1/containers', headers: bearer(viewer) });
    expect(response.statusCode).toBe(503);
    // Like every 5xx, the body says no more than the status.
    expect(response.json().message).toBe('Service Unavailable');
  });

  test('a viewer cannot start, stop or restart, and nothing changes', async () => {
    const { app, viewer } = await setup();
    const response = await app.inject({
      method: 'POST',
      url: '/v1/containers/plex/stop',
      headers: bearer(viewer),
    });
    expect(response.statusCode).toBe(403);
    const list = (await app.inject({ url: '/v1/containers', headers: bearer(viewer) })).json();
    expect(list.find((c: { name: string }) => c.name === 'plex').state).toBe('running');
  });

  test('an operator stops and starts, audited; repeating changes nothing', async () => {
    const { app, operator, stateDir } = await setup();
    const act = (name: string, action: string) =>
      app.inject({ method: 'POST', url: `/v1/containers/${name}/${action}`, headers: bearer(operator) });

    const stopped = await act('plex', 'stop');
    expect(stopped.statusCode).toBe(200);
    expect(stopped.json()).toMatchObject({
      name: 'plex',
      action: 'stop',
      changed: true,
      container: { name: 'plex', state: 'exited' },
    });
    expect((await act('plex', 'stop')).json().changed).toBe(false);
    expect((await act('plex', 'start')).json()).toMatchObject({ changed: true, container: { state: 'running' } });
    expect((await act('plex', 'restart')).json().changed).toBe(true);

    // The result is written once the response has gone out, so wait for it.
    await expect.poll(async () => (await readAudit(stateDir)).at(-1)?.phase).toBe('result');
    const audit = await readAudit(stateDir);
    expect(audit.filter((entry) => entry.action === 'POST /v1/containers/plex/stop')).toHaveLength(4);
    expect(audit.at(-1)).toMatchObject({ phase: 'result', outcome: '200' });
  });

  test('unknown containers, names and actions are refused', async () => {
    const { app, operator } = await setup();
    const act = (path: string) =>
      app.inject({ method: 'POST', url: `/v1/containers/${path}`, headers: bearer(operator) });
    expect((await act('nope/start')).statusCode).toBe(404);
    expect((await act('..%2Fimages/start')).statusCode).toBe(400);
    expect((await act('plex/kill')).statusCode).toBe(400);
    expect((await act('plex/remove')).statusCode).toBe(400);
  });

  test('logs are for operators only, audited, oldest first, with stderr marked', async () => {
    const { app, viewer, operator, stateDir } = await setup();
    const logs = (name: string, token: string, query = '') =>
      app.inject({ url: `/v1/containers/${name}/logs${query}`, headers: bearer(token) });

    expect((await logs('plex', viewer)).statusCode).toBe(403);
    const plex = await logs('plex', operator);
    expect(plex.statusCode).toBe(200);
    expect(plex.json()).toEqual({
      name: 'plex',
      truncated: false,
      lines: [
        { stream: 'stdout', at: '2026-12-02T08:00:00.123Z', text: 'Starting Plex Media Server' },
        { stream: 'stderr', at: '2026-12-02T08:00:01.000Z', text: 'WARN could not reach plex.tv' },
        { stream: 'stdout', at: '2026-12-02T08:00:02.000Z', text: 'Libraries: Filmes, Séries' },
      ],
    });

    const tail = (await logs('nginx-proxy', operator, '?tail=2')).json();
    expect(tail.lines.map((line: { text: string }) => line.text)).toEqual([
      'GET /path/299 200',
      'GET /path/300 200',
    ]);
    expect((await logs('nginx-proxy', operator)).json().lines).toHaveLength(200);
    expect((await logs('nginx-proxy', operator, '?tail=5000')).statusCode).toBe(400);

    const tty = (await logs('terminal-app', operator)).json();
    expect(tty.lines[0]).toEqual({
      stream: 'stdout',
      at: '2026-12-02T09:00:00.000Z',
      text: 'ready on a terminal',
    });
    expect((await logs('nope', operator)).statusCode).toBe(404);

    const audit = await readAudit(stateDir);
    expect(audit.some((entry) => entry.action === 'GET /v1/containers/plex/logs')).toBe(true);
  });
});

describe('docker live events', () => {
  test('containers once per change, stats on every tick', async () => {
    const harness = await createHarness(fixtures, { eventTickMs: 30 });
    await harness.app.listen({ host: '127.0.0.1', port: 0 });
    const { port } = harness.app.server.address() as AddressInfo;
    const { token } = await harness.devices.add('Phone', 'viewer');
    const socket = new WebSocket(`wss://127.0.0.1:${port}/v1/events`, {
      headers: bearer(token),
      rejectUnauthorized: false,
    });
    const messages: { type: string; data?: unknown }[] = [];
    const waiters: (() => void)[] = [];
    socket.on('message', (data) => {
      messages.push(JSON.parse(String(data)));
      for (const wake of waiters.splice(0)) wake();
    });
    const until = async (check: () => boolean) => {
      while (!check()) await new Promise<void>((resolve) => waiters.push(resolve));
    };
    await until(() => messages.length > 0);
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['containers', 'containerStats'] }));
    type Stats = { name: string; cpuPercent: number | null }[];
    const cpuOf = (m: { data?: unknown }) =>
      (m.data as Stats).find((stats) => stats.name === 'nginx-proxy')?.cpuPercent ?? null;
    // Readings are a second apart at least, so CPU shows up on a later message.
    await until(() => messages.some((m) => m.type === 'containerStats' && cpuOf(m) !== null));
    expect(messages.filter((m) => m.type === 'containerStats').length).toBeGreaterThan(2);
    expect(messages.filter((m) => m.type === 'containers')).toHaveLength(1);
    socket.close();
  });
});
