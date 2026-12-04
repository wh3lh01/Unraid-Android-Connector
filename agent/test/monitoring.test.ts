import type { AddressInfo } from 'node:net';
import { fileURLToPath } from 'node:url';
import { describe, expect, test } from 'vitest';
import { WebSocket } from 'ws';

import { createFixtureRunner, type CommandRunner } from '../src/adapters/command.ts';
import { createFileSource, type FileSource } from '../src/adapters/file-source.ts';
import { readArrayState } from '../src/adapters/emhttp.ts';
import { readCpuTimes, readNetworkCounters } from '../src/adapters/proc.ts';
import { parseSmart } from '../src/adapters/smart.ts';
import { createSystemMonitor } from '../src/features/system.ts';
import { createHarness } from './harness.ts';

const root = fileURLToPath(new URL('./fixtures/unraid-7', import.meta.url));
const fixtures = createFileSource(root);
const bearer = (token: string) => ({ authorization: `Bearer ${token}` });

/** A source whose files can be swapped while a test runs. */
function mutableSource(): FileSource & { set(path: string, text: string): void } {
  const overrides = new Map<string, string>();
  return {
    ...fixtures,
    set: (path, text) => void overrides.set(path, text),
    readText: async (path) => overrides.get(path) ?? fixtures.readText(path),
  };
}

/** Counts every program run and delegates to the fixture tree. */
function countingRunner(): CommandRunner & { calls: string[] } {
  const inner = createFixtureRunner(root);
  const calls: string[] = [];
  return {
    calls,
    run(file, args, timeoutMs) {
      calls.push([file, ...args].join(' '));
      return inner.run(file, args, timeoutMs);
    },
  };
}

describe('proc', () => {
  test('cpu totals and cores', async () => {
    const cpu = await readCpuTimes(fixtures);
    expect(cpu.cores).toBe(8);
    expect(cpu.idle).toBe(85023910 + 1203454);
    expect(cpu.total).toBe(4705362 + 1342 + 2101876 + 85023910 + 1203454 + 87211);
  });

  test('network leaves out loopback, virtual links and members of a bond or bridge', async () => {
    const names = (await readNetworkCounters(fixtures)).map((counters) => counters.name);
    expect(names).toEqual(['br0']);
  });
});

describe('system monitor', () => {
  test('rates come from the difference between two readings', async () => {
    const source = mutableSource();
    let clock = 0;
    const monitor = createSystemMonitor(source, () => clock);

    const first = await monitor.snapshot();
    expect(first.cpu.usagePercent).toBeNull();
    expect(first.network[0]?.rxBytesPerSecond).toBeNull();
    expect(first.uptimeSeconds).toBe(1123456);
    expect(first.memory.usedBytes).toBe((131817372 - 110259848) * 1024);

    // Two seconds later: 1000 ticks, 250 of them idle; eth0 got 2 MB, sent 1 MB.
    source.set('/proc/stat', 'cpu  4706112 1342 2101876 85024160 1203454 0 87211 0 0 0\ncpu0 1\n');
    source.set(
      '/proc/net/dev',
      'Inter-| Receive\n  br0: 812347678901 0 0 0 0 0 0 0 356790012345 0 0 0 0 0 0 0\n',
    );
    clock = 2000;
    const second = await monitor.snapshot();
    expect(second.cpu.usagePercent).toBe(75);
    expect(second.cpu.cores).toBe(1);
    expect(second.network).toEqual([
      { name: 'br0', rxBytesPerSecond: 1000000, txBytesPerSecond: 500000 },
    ]);
  });

  test('callers within a second share one reading', async () => {
    let reads = 0;
    const source: FileSource = {
      ...fixtures,
      readText: (path) => {
        if (path === '/proc/stat') reads++;
        return fixtures.readText(path);
      },
    };
    let clock = 0;
    const monitor = createSystemMonitor(source, () => clock);
    await Promise.all([monitor.snapshot(), monitor.snapshot()]);
    clock = 300;
    await monitor.snapshot();
    expect(reads).toBe(1);
    clock = 500;
    await monitor.snapshot();
    expect(reads).toBe(2);
  });

  test('a counter that went backwards gives no rate', async () => {
    const source = mutableSource();
    let clock = 0;
    const monitor = createSystemMonitor(source, () => clock);
    await monitor.snapshot();
    source.set('/proc/net/dev', 'Inter-| Receive\n  br0: 5 0 0 0 0 0 0 0 5 0 0 0 0 0 0 0\n');
    clock = 2000;
    expect((await monitor.snapshot()).network[0]?.rxBytesPerSecond).toBeNull();
  });
});

describe('parity', () => {
  test('a running check has speed and time left', async () => {
    const source = mutableSource();
    source.set(
      '/var/local/emhttp/var.ini',
      'mdState="STARTED"\nmdResyncAction="check P"\nmdResync="1000000"\n' +
        'mdResyncPos="250000"\nmdResyncSize="1000000"\nmdResyncDt="10"\nmdResyncDb="20000"\n',
    );
    const { parity } = await readArrayState(source);
    expect(parity).toEqual({
      action: 'check P',
      status: 'running',
      positionBytes: 250000 * 1024,
      sizeBytes: 1000000 * 1024,
      progressPercent: 25,
      speedBytesPerSecond: 2000 * 1024,
      remainingSeconds: 375,
    });
  });

  test('mdResync at 0 means paused, whatever the rate window says', async () => {
    const source = mutableSource();
    source.set(
      '/var/local/emhttp/var.ini',
      'mdState="STARTED"\nmdResync="0"\nmdResyncPos="5"\nmdResyncSize="10"\nmdResyncDt="3"\nmdResyncDb="9"\n',
    );
    expect((await readArrayState(source)).parity.status).toBe('paused');
  });

  test('no position means no operation', async () => {
    const source = mutableSource();
    source.set('/var/local/emhttp/var.ini', 'mdState="STARTED"\nmdResyncPos="0"\nmdResyncAction="check P"\n');
    const { parity } = await readArrayState(source);
    expect(parity.status).toBe('idle');
    expect(parity.action).toBeNull();
    expect(parity.progressPercent).toBeNull();
  });
});

describe('smart', () => {
  test('a failing disk keeps its flags and failed attributes', () => {
    const report = parseSmart(
      24,
      JSON.stringify({
        smart_status: { passed: false },
        ata_smart_attributes: {
          table: [
            { id: 5, name: 'Reallocated_Sector_Ct', value: 1, worst: 1, thresh: 5, when_failed: 'now', raw: { value: 9, string: '9' } },
          ],
        },
      }),
    );
    expect(report.state).toBe('ok');
    expect(report.passed).toBe(false);
    expect(report.exitFlags).toEqual(['diskFailing', 'prefailAttributeFailing']);
    expect(report.attributes[0]?.failed).toBe('now');
  });

  test('output that is not JSON still reports the exit code', () => {
    const report = parseSmart(2, 'Smartctl open device: /dev/sdz failed');
    expect(report.state).toBe('unavailable');
    expect(report.passed).toBeNull();
  });

  async function smart(slot: string, options: { source?: FileSource; commands?: CommandRunner } = {}) {
    const { app, devices } = await createHarness(options.source ?? fixtures, {
      commands: options.commands,
    });
    const { token } = await devices.add('Phone', 'viewer');
    return app.inject({ url: `/v1/disks/${slot}/smart`, headers: bearer(token) });
  }

  test('a viewer can read SMART; exit 24 is a failing disk', async () => {
    const commands = countingRunner();
    const response = await smart('disk1', { commands });
    expect(response.statusCode).toBe(200);
    const body = response.json();
    expect(body).toMatchObject({ slot: 'disk1', state: 'ok', passed: false, exitCode: 24 });
    expect(body.exitFlags).toEqual(['diskFailing', 'prefailAttributeFailing']);
    expect(commands.calls).toEqual(['/usr/sbin/smartctl -n standby -H -A -j /dev/sdi']);
  });

  test('nvme health', async () => {
    const body = (await smart('cache', { commands: countingRunner() })).json();
    expect(body).toMatchObject({ state: 'ok', passed: true, temperatureCelsius: 37 });
    expect(body.nvme).toEqual({ criticalWarning: 0, percentageUsed: 3, mediaErrors: 0 });
  });

  test('a disk smartctl finds asleep is reported as standby', async () => {
    const body = (await smart('bulk', { commands: countingRunner() })).json();
    expect(body).toMatchObject({ state: 'standby', passed: null, exitCode: 2 });
  });

  test('a disk emhttp knows is asleep is not even asked', async () => {
    const source = mutableSource();
    source.set(
      '/var/local/emhttp/disks.ini',
      '["disk1"]\ndevice="sdi"\nid="EXAMPLE"\nspundown="1"\ntemp="*"\n',
    );
    const commands = countingRunner();
    const body = (await smart('disk1', { source, commands })).json();
    expect(body.state).toBe('skipped');
    expect(commands.calls).toEqual([]);
  });

  test('the USB boot device is not probed', async () => {
    const commands = countingRunner();
    expect((await smart('flash', { commands })).json().state).toBe('unsupported');
    expect(commands.calls).toEqual([]);
  });

  test('a device name that is not a plain block device is never passed on', async () => {
    const source = mutableSource();
    source.set('/var/local/emhttp/disks.ini', '["disk1"]\ndevice="sda -d test"\nid="EXAMPLE"\n');
    const commands = countingRunner();
    expect((await smart('disk1', { source, commands })).json().state).toBe('unsupported');
    expect(commands.calls).toEqual([]);
  });

  test('unknown and malformed slots', async () => {
    expect((await smart('disk7')).statusCode).toBe(404);
    expect((await smart('..%2Fetc')).statusCode).toBe(400);
  });

  test('smartctl failing to run is a 503 and is not cached', async () => {
    const commands = countingRunner();
    const { app, devices } = await createHarness(fixtures, { commands });
    const { token } = await devices.add('Phone', 'viewer');
    const ask = () => app.inject({ url: '/v1/disks/bulk2/smart', headers: bearer(token) });
    expect((await ask()).statusCode).toBe(503);
    expect((await ask()).statusCode).toBe(503);
    expect(commands.calls).toHaveLength(2);
  });

  test('results are cached for a minute per disk', async () => {
    const commands = countingRunner();
    let clock = 0;
    const { app, devices } = await createHarness(fixtures, { commands, now: () => clock });
    const { token } = await devices.add('Phone', 'viewer');
    const ask = () => app.inject({ url: '/v1/disks/parity/smart', headers: bearer(token) });
    await Promise.all([ask(), ask()]);
    clock = 59_000;
    await ask();
    expect(commands.calls).toHaveLength(1);
    clock = 61_000;
    await ask();
    expect(commands.calls).toHaveLength(2);
  });
});

describe('http', () => {
  test('system, array and disks need a token and serialise every field', async () => {
    const { app, devices } = await createHarness(fixtures);
    const { token } = await devices.add('Phone', 'viewer');
    for (const url of ['/v1/system', '/v1/array', '/v1/disks']) {
      expect((await app.inject({ url })).statusCode).toBe(401);
      expect((await app.inject({ url, headers: bearer(token) })).statusCode).toBe(200);
    }
    const system = (await app.inject({ url: '/v1/system', headers: bearer(token) })).json();
    expect(Object.keys(system)).toEqual([
      'uptimeSeconds',
      'cpu',
      'memory',
      'temperatures',
      'load',
      'network',
    ]);
    const disks = (await app.inject({ url: '/v1/disks', headers: bearer(token) })).json();
    expect(disks[1].filesystem.usedBytes).toBe(177050732 * 1024);
    const array = (await app.inject({ url: '/v1/array', headers: bearer(token) })).json();
    expect(array.parity.status).toBe('paused');
    expect(array.lastParityCheck.exitCode).toBe(-4);
  });
});

describe('live events', () => {
  async function connect(tickMs = 50, source: FileSource = fixtures) {
    const harness = await createHarness(source, { eventTickMs: tickMs });
    await harness.app.listen({ host: '127.0.0.1', port: 0 });
    const { port } = harness.app.server.address() as AddressInfo;
    const { token, device } = await harness.devices.add('Phone', 'viewer');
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
    return { ...harness, socket, messages, until, deviceId: device.id };
  }

  test('greets with the topics and sends nothing unasked', async () => {
    const { socket, messages } = await connect(20);
    expect(messages[0]).toEqual({
      type: 'hello',
      apiVersion: '1',
      topics: [
        'system',
        'array',
        'disks',
        'containers',
        'containerStats',
        'vms',
        'vmStats',
        'notifications',
      ],
    });
    await new Promise((resolve) => setTimeout(resolve, 120));
    expect(messages).toHaveLength(1);
    socket.close();
  });

  test('a subscriber gets the current state at once, then system on every tick', async () => {
    const { socket, messages, until } = await connect(30);
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['system', 'disks'] }));
    await until(() => messages.some((m) => m.type === 'disks'));
    await until(() => messages.filter((m) => m.type === 'system').length >= 3);
    expect(messages.some((m) => m.type === 'array')).toBe(false);
    // The disks did not change, so they were sent once.
    expect(messages.filter((m) => m.type === 'disks')).toHaveLength(1);
    socket.close();
  });

  test('each client gets figures at the pace it asked for', async () => {
    // Ticks of 10 ms: 500 ms is 50 ticks, so a fast pace is checked against it.
    const { socket, messages, until } = await connect(10);
    const systems = () => messages.filter((m) => m.type === 'system').length;
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['system'], intervalMs: 60_000 }));
    await until(() => systems() === 1);
    await new Promise((resolve) => setTimeout(resolve, 150));
    expect(systems()).toBe(1); // a minute apart: nothing more yet
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['system'], intervalMs: 500 }));
    // The new pace starts at once, then goes on every 50 ticks.
    await until(() => systems() >= 2);
    socket.close();
  });

  test('a pace out of range is refused', async () => {
    const { socket, messages, until } = await connect(20);
    for (const intervalMs of [100, 120_000, 1.5, '1000']) {
      socket.send(JSON.stringify({ type: 'subscribe', topics: ['system'], intervalMs }));
    }
    await until(() => messages.filter((m) => m.type === 'error').length === 4);
    expect(messages.some((m) => m.type === 'system')).toBe(false);
    socket.close();
  });

  test('storage updates go out when emhttp changes', async () => {
    const source = mutableSource();
    const { socket, messages, until } = await connect(20, source);
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['array'] }));
    await until(() => messages.some((m) => m.type === 'array'));
    source.set('/var/local/emhttp/var.ini', 'mdState="STOPPED"\n');
    await until(() =>
      messages.some((m) => m.type === 'array' && (m.data as { mdState: string }).mdState === 'STOPPED'),
    );
    socket.close();
  });

  test('a bad message gets an error and changes nothing', async () => {
    const { socket, messages, until } = await connect(20);
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['system', 'secrets'] }));
    await until(() => messages.some((m) => m.type === 'error'));
    socket.send('not json');
    await until(() => messages.filter((m) => m.type === 'error').length === 2);
    await new Promise((resolve) => setTimeout(resolve, 80));
    expect(messages.some((m) => m.type === 'system')).toBe(false);
    socket.close();
  });

  test('revoking the device closes a subscribed socket', async () => {
    const { socket, messages, until, devices, deviceId } = await connect(20);
    socket.send(JSON.stringify({ type: 'subscribe', topics: ['system'] }));
    await until(() => messages.some((m) => m.type === 'system'));
    const closed = new Promise((resolve) => socket.on('close', resolve));
    await devices.revoke(deviceId);
    await closed;
  });
});
