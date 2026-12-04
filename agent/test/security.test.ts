import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { request } from 'node:https';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import type { TLSSocket } from 'node:tls';
import { describe, expect, test } from 'vitest';
import { WebSocket } from 'ws';

import type { FileSource } from '../src/adapters/file-source.ts';
import { createAudit } from '../src/core/audit.ts';
import { loadDevices } from '../src/core/devices.ts';
import { createPairing, PAIRING_TTL_MS } from '../src/core/pairing.ts';
import { createRateLimit } from '../src/core/rate-limit.ts';
import { loadTlsIdentity } from '../src/core/tls.ts';
import { createHarness, createStateDir } from './harness.ts';

const noFile = () => Promise.reject(new Error('no file'));
const source: FileSource = { readText: noFile, listDir: noFile, readBytes: noFile };

const bearer = (token: string) => ({ authorization: `Bearer ${token}` });

async function readAudit(stateDir: string): Promise<Record<string, string>[]> {
  const text = await readFile(join(stateDir, 'audit.log'), 'utf8');
  return text
    .trim()
    .split('\n')
    .map((line) => JSON.parse(line) as Record<string, string>);
}

async function openSocket(url: string, token: string) {
  const socket = new WebSocket(url, { headers: bearer(token), rejectUnauthorized: false });
  const closed = new Promise<void>((resolve) => socket.on('close', () => resolve()));
  const greeting = await new Promise<string>((resolve, reject) => {
    socket.on('message', (data) => resolve(String(data)));
    socket.on('error', reject);
  });
  return { socket, closed, greeting };
}

describe('tls', () => {
  test('the identity is created once and kept', async () => {
    const dir = await createStateDir();
    const first = await loadTlsIdentity(dir);
    expect(first.fingerprint).toMatch(/^[0-9a-f]{64}$/);
    expect(await loadTlsIdentity(dir)).toEqual(first);
  });

  test('a missing half is an error, never a new identity', async () => {
    const dir = await createStateDir();
    await loadTlsIdentity(dir);
    await rm(join(dir, 'tls-key.pem'));
    await expect(loadTlsIdentity(dir)).rejects.toThrow('Incomplete TLS identity');
  });

  test('the server presents the pinned certificate over TLS 1.3', async () => {
    const { app, tls } = await createHarness(source);
    await app.listen({ host: '127.0.0.1', port: 0 });
    const { port } = app.server.address() as AddressInfo;
    const seen = await new Promise((resolve, reject) => {
      request({ host: '127.0.0.1', port, rejectUnauthorized: false, agent: false }, (response) => {
        const socket = response.socket as TLSSocket;
        resolve([
          socket.getPeerCertificate().fingerprint256.replaceAll(':', '').toLowerCase(),
          socket.getProtocol(),
          response.statusCode,
        ]);
        response.resume();
      })
        .on('error', reject)
        .end();
    });
    expect(seen).toEqual([tls.fingerprint, 'TLSv1.3', 401]);
  });
});

describe('pairing', () => {
  test('a code pairs one device, once, with the role chosen on the server', async () => {
    const { app, admin, tls, stateDir } = await createHarness(source);
    const opened = await admin.inject({
      method: 'POST',
      url: '/pairing',
      payload: { role: 'viewer', host: '10.0.0.10' },
    });
    const uri = new URL(opened.json<{ uri: string }>().uri);
    expect(uri.searchParams.get('url')).toBe('https://10.0.0.10:8750');
    expect(uri.searchParams.get('fp')).toBe(tls.fingerprint);

    const pair = () =>
      app.inject({
        method: 'POST',
        url: '/v1/pair',
        headers: { authorization: `Pairing ${uri.searchParams.get('code')}` },
        payload: { deviceName: 'Phone' },
      });
    const paired = await pair();
    expect(paired.statusCode).toBe(201);
    const { token, role } = paired.json<{ token: string; role: string }>();
    expect(role).toBe('viewer');
    expect((await pair()).statusCode).toBe(401);

    const allowed = await app.inject({ url: '/v1/capabilities', headers: bearer(token) });
    expect(allowed.statusCode).toBe(200);

    const written =
      (await readFile(join(stateDir, 'devices.json'), 'utf8')) +
      (await readFile(join(stateDir, 'audit.log'), 'utf8'));
    expect(written).not.toContain(token.split('.')[1]);
    expect(written).not.toContain(uri.searchParams.get('code'));
  });

  test('two requests racing for one code pair one device', async () => {
    const { app, pairing, devices } = await createHarness(source);
    const { code } = pairing.open('viewer');
    const attempt = () =>
      app.inject({
        method: 'POST',
        url: '/v1/pair',
        headers: { authorization: `Pairing ${code}` },
        payload: { deviceName: 'Phone' },
      });
    const codes = (await Promise.all([attempt(), attempt()])).map((r) => r.statusCode);
    expect(codes.sort()).toEqual([201, 401]);
    expect(devices.list()).toHaveLength(1);
  });

  test('codes expire and a new one replaces the old', () => {
    let now = 0;
    const pairing = createPairing(() => now);
    const first = pairing.open('viewer').code;
    const second = pairing.open('operator').code;
    expect(pairing.isValid(first)).toBe(false);
    expect(pairing.isValid(second)).toBe(true);
    now = PAIRING_TTL_MS;
    expect(pairing.consume(second)).toBeNull();
  });

  test('a device name cannot carry control characters', async () => {
    const { app, pairing } = await createHarness(source);
    const response = await app.inject({
      method: 'POST',
      url: '/v1/pair',
      headers: { authorization: `Pairing ${pairing.open('viewer').code}` },
      payload: { deviceName: 'a\u001b[2J' },
    });
    expect(response.statusCode).toBe(400);
  });
});

describe('access', () => {
  test('a viewer gets 403 on an action and the action does not run', async () => {
    const { app, devices } = await createHarness(source);
    let runs = 0;
    app.post('/v1/action', async () => ({ runs: ++runs }));
    const viewer = await devices.add('Tablet', 'viewer');
    const operator = await devices.add('Phone', 'operator');
    const act = (token: string) =>
      app.inject({ method: 'POST', url: '/v1/action', headers: bearer(token) });

    expect((await act(viewer.token)).statusCode).toBe(403);
    expect(runs).toBe(0);
    expect((await act(operator.token)).statusCode).toBe(200);
    expect(runs).toBe(1);
  });

  test('no route, known or not, answers without credentials', async () => {
    const { app } = await createHarness(source);
    for (const url of ['/v1/capabilities', '/v1/events', '/nope']) {
      expect((await app.inject(url)).statusCode).toBe(401);
    }
    expect((await app.inject({ method: 'POST', url: '/v1/pair' })).statusCode).toBe(401);
  });

  test('a bad request is refused before its body is parsed', async () => {
    const { app } = await createHarness(source);
    const response = await app.inject({
      method: 'POST',
      url: '/v1/pair',
      headers: { 'content-type': 'application/json' },
      payload: '{not json',
    });
    expect(response.statusCode).toBe(401);
  });

  test('a device revoked while its body is arriving does not act', async () => {
    const { app, devices } = await createHarness(source);
    const { device, token } = await devices.add('Phone', 'operator');
    let ran = false;
    app.post(
      '/v1/action',
      { preValidation: async () => void (await devices.revoke(device.id)) },
      async () => (ran = true),
    );
    const response = await app.inject({
      method: 'POST',
      url: '/v1/action',
      headers: bearer(token),
    });
    expect(response.statusCode).toBe(401);
    expect(ran).toBe(false);
  });

  test('repeated failures are limited', async () => {
    const { app } = await createHarness(source);
    const codes: number[] = [];
    for (let i = 0; i < 11; i++) {
      codes.push((await app.inject({ url: '/v1/capabilities', headers: bearer('x.y') })).statusCode);
    }
    expect(codes).toEqual([...Array<number>(10).fill(401), 429]);
  });

  test('the limit resets after a minute', () => {
    let now = 0;
    const limit = createRateLimit(1, () => now);
    limit.hit('a');
    expect(limit.isExceeded('a')).toBe(true);
    expect(limit.isExceeded('b')).toBe(false);
    now = 60_000;
    expect(limit.isExceeded('a')).toBe(false);
  });

  test('internal errors are not described to the client', async () => {
    const { app, devices } = await createHarness(source);
    app.get('/v1/broken', async () => {
      throw new Error('secret detail');
    });
    const { token } = await devices.add('Phone', 'viewer');
    const response = await app.inject({ url: '/v1/broken', headers: bearer(token) });
    expect(response.statusCode).toBe(500);
    expect(response.body).not.toContain('secret detail');
  });
});

describe('revocation', () => {
  test('cuts HTTP and WebSocket at once and leaves other devices alone', async () => {
    const { app, admin, devices } = await createHarness(source);
    await app.listen({ host: '127.0.0.1', port: 0 });
    const url = `wss://127.0.0.1:${(app.server.address() as AddressInfo).port}/v1/events`;
    const lost = await devices.add('Lost phone', 'operator');
    const kept = await devices.add('Phone', 'viewer');
    const lostSocket = await openSocket(url, lost.token);
    const keptSocket = await openSocket(url, kept.token);
    expect(JSON.parse(lostSocket.greeting)).toMatchObject({ type: 'hello', apiVersion: '1' });

    const revoked = await admin.inject({ method: 'DELETE', url: `/devices/${lost.device.id}` });
    expect(revoked.statusCode).toBe(204);
    await lostSocket.closed;

    const status = async (token: string) =>
      (await app.inject({ url: '/v1/capabilities', headers: bearer(token) })).statusCode;
    expect(await status(lost.token)).toBe(401);
    expect(await status(kept.token)).toBe(200);
    expect(keptSocket.socket.readyState).toBe(WebSocket.OPEN);
    await expect(openSocket(url, lost.token)).rejects.toThrow('401');
    keptSocket.socket.terminate();
  });

  test('survives a restart', async () => {
    const dir = await createStateDir();
    const before = await loadDevices(dir);
    const kept = await before.add('Phone', 'viewer');
    const lost = await before.add('Lost phone', 'viewer');
    await before.revoke(lost.device.id);
    const after = await loadDevices(dir);
    expect(after.authenticate(kept.token)?.id).toBe(kept.device.id);
    expect(after.authenticate(lost.token)).toBeNull();
  });

  test('a damaged device list stops the agent', async () => {
    const dir = await createStateDir();
    await writeFile(join(dir, 'devices.json'), '[{"id":"x"}]');
    await expect(loadDevices(dir)).rejects.toThrow('Invalid');
  });
});

describe('audit', () => {
  test('an action leaves its start and its result', async () => {
    const { app, devices, stateDir } = await createHarness(source);
    app.post('/v1/action', async () => ({}));
    const { device, token } = await devices.add('Phone', 'operator');
    await app.inject({ method: 'POST', url: '/v1/action', headers: bearer(token) });
    await expect.poll(async () => (await readAudit(stateDir)).length).toBe(2);
    const [start, result] = await readAudit(stateDir);
    expect(start).toMatchObject({ phase: 'start', action: 'POST /v1/action' });
    expect(start?.actor).toBe(`device:${device.id}`);
    expect(result).toMatchObject({ phase: 'result', outcome: '200', id: start?.id });
  });

  test('an action that cannot be audited does not run', async () => {
    const { app, devices, stateDir } = await createHarness(source);
    await mkdir(join(stateDir, 'audit.log'));
    let ran = false;
    app.post('/v1/action', async () => (ran = true));
    const { token } = await devices.add('Phone', 'operator');
    const response = await app.inject({
      method: 'POST',
      url: '/v1/action',
      headers: bearer(token),
    });
    expect(response.statusCode).toBe(500);
    expect(ran).toBe(false);
  });

  test('a revocation that cannot be audited still cuts access', async () => {
    const { admin, devices, stateDir } = await createHarness(source);
    await mkdir(join(stateDir, 'audit.log'));
    const { device, token } = await devices.add('Lost phone', 'operator');
    const response = await admin.inject({ method: 'DELETE', url: `/devices/${device.id}` });
    expect(response.statusCode).toBe(500);
    expect(devices.authenticate(token)).toBeNull();
    expect((await loadDevices(stateDir)).list()).toEqual([]);
  });

  test('the log rotates at 1 MB', async () => {
    const dir = await createStateDir();
    await writeFile(join(dir, 'audit.log'), 'x'.repeat(1024 * 1024));
    await createAudit(dir).run('local', 'test', async () => undefined);
    expect(await readAudit(dir)).toHaveLength(2);
    expect((await readFile(join(dir, 'audit.log.1'))).length).toBe(1024 * 1024);
  });
});
