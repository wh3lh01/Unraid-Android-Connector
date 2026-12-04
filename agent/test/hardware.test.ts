import { describe, expect, test } from 'vitest';

import { createFileSource, type FileSource } from '../src/adapters/file-source.ts';
import { findSensors, readMachine, readTemperatures } from '../src/adapters/hardware.ts';
import { parseVmIcon } from '../src/adapters/libvirt.ts';
import { createNotificationReader, parseNotification } from '../src/adapters/notifications.ts';
import { readCpuInfo, readCpuTimes } from '../src/adapters/proc.ts';
import { createSystemMonitor } from '../src/features/system.ts';
import { createHarness, FIXTURE_ROOT } from './harness.ts';

const fixtures = createFileSource(FIXTURE_ROOT);
const bearer = (token: string) => ({ authorization: `Bearer ${token}` });

function withOverrides(overrides: Record<string, string>): FileSource {
  return { ...fixtures, readText: async (path) => overrides[path] ?? fixtures.readText(path) };
}

describe('cpu', () => {
  test('per logical CPU ticks, by number', async () => {
    const { threads } = await readCpuTimes(fixtures);
    expect(threads).toHaveLength(8);
    expect(threads[0]).toEqual({
      total: 590112 + 170 + 262801 + 10627543 + 150300 + 30021,
      idle: 10627543 + 150300,
    });
  });

  test('model, clock and the threads of each core', async () => {
    expect(await readCpuInfo(fixtures)).toEqual({
      model: 'Intel(R) Core(TM) i7-10700 CPU @ 2.90GHz',
      mhz: 3350,
      coreThreads: [
        [0, 4],
        [1, 5],
        [2, 6],
        [3, 7],
      ],
      sockets: 1,
      virtualization: 'VT-x',
    });
  });

  test('each thread gets its own use from two readings', async () => {
    const overrides: Record<string, string> = {};
    let clock = 0;
    const monitor = createSystemMonitor(withOverrides(overrides), () => clock);
    overrides['/proc/stat'] = 'cpu  100 0 0 100 0 0 0 0\ncpu0 50 0 0 50\ncpu1 50 0 0 50\n';
    expect((await monitor.snapshot()).cpu.threads).toEqual([null, null]);
    // cpu0: 100 ticks, all busy; cpu1: 100 ticks, a quarter busy.
    overrides['/proc/stat'] = 'cpu  225 0 0 175 0 0 0 0\ncpu0 150 0 0 50\ncpu1 75 0 0 125\n';
    clock = 1000;
    expect((await monitor.snapshot()).cpu.threads).toEqual([100, 25]);
  });
});

describe('memory and temperatures', () => {
  test('the snapshot splits memory by who holds it', async () => {
    const { memory } = await createSystemMonitor(fixtures).snapshot();
    expect(memory).toMatchObject({
      totalBytes: 131817372 * 1024,
      freeBytes: 60123456 * 1024,
      zfsBytes: 8589934592,
      dockerBytes: 3221225472,
      vmsBytes: 4294967296,
    });
  });

  test('without ZFS or the cgroups the parts are unknown, not zero', async () => {
    const empty: FileSource = {
      ...fixtures,
      readText: (path) =>
        /arcstats|cgroup/.test(path) ? Promise.reject(new Error('ENOENT')) : fixtures.readText(path),
    };
    const { memory } = await createSystemMonitor(empty).snapshot();
    expect(memory).toMatchObject({ zfsBytes: null, dockerBytes: null, vmsBytes: null });
  });

  test('sensors: disks and implausible readings are left out', async () => {
    const sensors = await findSensors(fixtures);
    expect(sensors.map(({ chip, label }) => `${chip}/${label}`)).toEqual([
      'acpitz/temp1',
      'coretemp/Package id 0',
      'coretemp/Core 0',
      'nct6798/SYSTIN',
      'nct6798/AUXTIN0',
    ]);
    expect(await readTemperatures(fixtures, sensors)).toEqual([
      { chip: 'acpitz', kind: 'board', label: 'temp1', celsius: 27.8 },
      { chip: 'coretemp', kind: 'cpu', label: 'Package id 0', celsius: 52 },
      { chip: 'coretemp', kind: 'cpu', label: 'Core 0', celsius: 49 },
      { chip: 'nct6798', kind: 'board', label: 'SYSTIN', celsius: 34 },
    ]);
  });

  test('no hwmon at all means no temperatures', async () => {
    const none: FileSource = { ...fixtures, listDir: () => Promise.reject(new Error('ENOENT')) };
    expect(await findSensors(none)).toEqual([]);
    expect((await createSystemMonitor(none).snapshot()).temperatures).toEqual([]);
  });
});

describe('hardware http', () => {
  test('a viewer reads the machine; never a serial number', async () => {
    const { app, devices } = await createHarness(fixtures);
    const { token } = await devices.add('Phone', 'viewer');
    expect((await app.inject({ url: '/v1/hardware' })).statusCode).toBe(401);
    const response = await app.inject({ url: '/v1/hardware', headers: bearer(token) });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      name: 'Tower',
      unraidVersion: '7.2.4',
      kernel: '6.12.24-Unraid',
      cpu: {
        model: 'Intel(R) Core(TM) i7-10700 CPU @ 2.90GHz',
        sockets: 1,
        cores: 4,
        threads: 8,
        maxMhz: 4800,
        minMhz: 800,
        cacheKiB: { l1d: 32, l1i: 32, l2: 256, l3: 16384 },
        virtualization: 'VT-x',
        iommu: true,
        coreThreads: [
          [0, 4],
          [1, 5],
          [2, 6],
          [3, 7],
        ],
      },
      // The board names the machine with the placeholder it shipped with.
      system: { vendor: null, name: null },
      board: {
        vendor: 'ASUSTeK COMPUTER INC.',
        name: 'PRIME Z490-P',
        biosVersion: '2403',
        biosDate: '03/02/2023',
      },
      memory: { totalBytes: 131817372 * 1024 },
    });
  });
});

describe('hardware details', () => {
  test('caches, virtualization and IOMMU are left out where the server has none', async () => {
    const bare: FileSource = {
      ...fixtures,
      listDir: () => Promise.reject(new Error('ENOENT')),
      readText: async (path) => {
        const text = await fixtures.readText(path);
        return path === '/proc/cpuinfo' ? text.replace(/^flags.*$/gm, 'flags\t\t: fpu sse') : text;
      },
    };
    const machine = await readMachine(bare);
    expect(machine.cacheKiB).toEqual({ l1d: null, l1i: null, l2: null, l3: null });
    expect(machine.iommu).toBe(false);
    expect((await readCpuInfo(bare)).virtualization).toBeNull();
    const amd = { ...fixtures, readText: async () => 'processor\t: 0\nflags\t\t: fpu svm lm\n' };
    expect((await readCpuInfo(amd)).virtualization).toBe('AMD-V');
  });
});

describe('notifications', () => {
  test('plain text, a WebUI link only, a known importance', () => {
    const notification = parseNotification(
      'x_1.notify',
      'timestamp=1796200000\nevent="Unraid Status"\nsubject="A &amp; B"\n' +
        'description="one<br>two <b>bold</b>"\nimportance="critical"\nlink="javascript:alert(1)"\n',
    );
    expect(notification).toEqual({
      id: 'x_1.notify',
      timestamp: new Date(1796200000 * 1000).toISOString(),
      event: 'Unraid Status',
      subject: 'A & B',
      description: 'one\ntwo bold',
      message: null,
      importance: 'unknown',
      link: null,
    });
  });

  test('unread and archived, newest first; other files ignored', async () => {
    const { unread, archived } = await createNotificationReader(fixtures).read();
    expect(unread.map((n) => n.id)).toEqual([
      'Unraid_Disk_1_1796300000.notify',
      'Unraid_Status_1796200000.notify',
    ]);
    expect(unread[0]).toMatchObject({ importance: 'warning', link: null });
    expect(unread[1]).toMatchObject({
      description: 'Array has 9 disks\n(including parity & pools)',
      link: '/Main',
    });
    expect(archived).toHaveLength(1);
    expect(archived[0]).toMatchObject({ importance: 'alert', message: 'line one\nline two' });
  });

  test('a file is read once, and forgotten when dismissed', async () => {
    const reads: string[] = [];
    let names: string[] | null = null;
    const source: FileSource = {
      ...fixtures,
      listDir: async (path) => {
        const listed = await fixtures.listDir(path);
        return path.endsWith('/unread') && names ? names : listed;
      },
      readBytes: (path, max) => {
        reads.push(path);
        return fixtures.readBytes(path, max);
      },
    };
    const reader = createNotificationReader(source);
    await reader.read();
    await reader.read();
    expect(reads).toHaveLength(3);
    names = ['Unraid_Status_1796200000.notify'];
    expect((await reader.read()).unread).toHaveLength(1);
    expect(reads).toHaveLength(3);
  });

  test('no folder yet means none', async () => {
    const source: FileSource = {
      ...fixtures,
      listDir: () => Promise.reject(Object.assign(new Error('ENOENT'), { code: 'ENOENT' })),
    };
    expect(await createNotificationReader(source).read()).toEqual({ unread: [], archived: [] });
  });

  test('a folder outside the settings rules falls back to the default', async () => {
    const source = withOverrides({
      '/boot/config/plugins/dynamix/dynamix.cfg': '[notify]\npath="/tmp/../etc"\n',
    });
    expect((await createNotificationReader(source).read()).unread).toHaveLength(2);
  });

  test('http: a viewer reads them', async () => {
    const { app, devices } = await createHarness(fixtures);
    const { token } = await devices.add('Phone', 'viewer');
    expect((await app.inject({ url: '/v1/notifications' })).statusCode).toBe(401);
    const response = await app.inject({ url: '/v1/notifications', headers: bearer(token) });
    expect(response.statusCode).toBe(200);
    expect(response.json().unread).toHaveLength(2);
  });
});

describe('vm icons', () => {
  test('only a plain image name is taken from the metadata', () => {
    expect(parseVmIcon('<vmtemplate xmlns="unraid" name="W" icon="windows11.png" os="w"/>')).toBe(
      'windows11.png',
    );
    expect(parseVmIcon('<vmtemplate icon="../../etc/shadow.png"/>')).toBeNull();
    expect(parseVmIcon('<vmtemplate icon="script.sh"/>')).toBeNull();
    expect(parseVmIcon('<vmtemplate name="none"/>')).toBeNull();
  });

  test('served as an image to a viewer; anything else is refused', async () => {
    const { app, devices } = await createHarness(fixtures);
    const { token } = await devices.add('Phone', 'viewer');
    const get = (file: string, headers: Record<string, string> = bearer(token)) =>
      app.inject({ url: `/v1/vms/icons/${file}`, headers });
    expect((await get('debian.png', {})).statusCode).toBe(401);
    const icon = await get('debian.png');
    expect(icon.statusCode).toBe(200);
    expect(icon.headers['content-type']).toBe('image/png');
    expect(icon.rawPayload.subarray(1, 4).toString()).toBe('PNG');
    expect((await get('missing.png')).statusCode).toBe(404);
    expect((await get('..%2F..%2Fetc%2Fpasswd')).statusCode).toBe(400);
    expect((await get('debian.svg')).statusCode).toBe(400);
  });
});
