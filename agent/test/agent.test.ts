import { readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { describe, expect, test } from 'vitest';

import { createFixtureDocker } from '../src/adapters/docker-fixture.ts';
import { createFixtureVirsh } from '../src/adapters/libvirt-fixture.ts';
import { readArrayState, readDisks } from '../src/adapters/emhttp.ts';
import { createFileSource, type FileSource } from '../src/adapters/file-source.ts';
import { parseIni } from '../src/adapters/ini.ts';
import { readLoadAverage, readMemoryInfo } from '../src/adapters/proc.ts';
import { loadConfig } from '../src/config.ts';
import { getCapabilities } from '../src/features/capabilities.ts';
import { createHarness } from './harness.ts';

const fixtures = createFileSource(
  fileURLToPath(new URL('./fixtures/unraid-7', import.meta.url)),
);

/** Fixture source with some paths replaced by text or an error. */
function withOverrides(overrides: Record<string, string | Error>): FileSource {
  return {
    ...fixtures,
    async readText(path) {
      const override = overrides[path];
      if (override instanceof Error) throw override;
      return override ?? fixtures.readText(path);
    },
  };
}

describe('adapters', () => {
  test('ini handles quoted sections, CRLF, comments and = in values', () => {
    const parsed = parseIni('a="1"\r\n; note\r\n["disk1"]\r\nurl="x=y"\r\n[plain]\r\nk=v');
    expect(parsed.get('')?.get('a')).toBe('1');
    expect(parsed.get('disk1')?.get('url')).toBe('x=y');
    expect(parsed.get('plain')?.get('k')).toBe('v');
  });

  test('proc', async () => {
    expect(await readLoadAverage(fixtures)).toEqual({ one: 6.5, five: 5.3, fifteen: 7.16 });
    expect(await readMemoryInfo(fixtures)).toEqual({
      totalBytes: 131817372 * 1024,
      availableBytes: 110259848 * 1024,
      freeBytes: 60123456 * 1024,
      // Buffers + Cached + SReclaimable - Shmem
      cacheBytes: (123456 + 45000000 + 2000000 - 1123456) * 1024,
    });
  });

  test('array state with a paused parity check', async () => {
    expect(await readArrayState(fixtures)).toEqual({
      version: '7.2.4',
      mdState: 'STARTED',
      fsState: 'Started',
      parity: {
        action: 'check P',
        status: 'paused',
        positionBytes: 1597185172 * 1024,
        sizeBytes: 25391267788 * 1024,
        progressPercent: 6.3,
        speedBytesPerSecond: null,
        remainingSeconds: null,
      },
      lastParityCheck: {
        startedAt: new Date(1796184011 * 1000).toISOString(),
        finishedAt: new Date(1796202015 * 1000).toISOString(),
        errors: 0,
        exitCode: -4,
      },
    });
  });

  test('disks skip empty slots and include pools and the boot device', async () => {
    const disks = await readDisks(fixtures);
    expect(disks.map((disk) => disk.slot)).toEqual([
      'parity',
      'disk1',
      'cache',
      'bulk',
      'bulk2',
      'flash',
    ]);
    expect(disks[0]).toEqual({
      slot: 'parity',
      id: 'EXAMPLE_PARITY_0001',
      device: 'sdh',
      type: 'Parity',
      status: 'DISK_OK',
      transport: 'ata',
      rotational: true,
      sizeBytes: 25391267788 * 1024,
      spunDown: false,
      temperatureCelsius: 49,
      errors: 0,
      filesystem: null,
    });
    expect(disks[1]?.filesystem).toEqual({
      type: 'xfs',
      status: 'Mounted',
      sizeBytes: 25389180876 * 1024,
      usedBytes: 177050732 * 1024,
      freeBytes: 25212130144 * 1024,
    });
    expect(disks[2]?.device).toBe('nvme0n1');
    expect(disks[2]?.rotational).toBe(false);
    // A second member of a pool carries no filesystem of its own.
    expect(disks[4]?.filesystem).toBeNull();
    expect(disks[5]?.temperatureCelsius).toBeNull();
  });

  test('a spun-down disk has no temperature (synthetic)', async () => {
    const [disk] = await readDisks(
      withOverrides({
        '/var/local/emhttp/disks.ini':
          '["disk1"]\ndevice="sdb"\nid="EXAMPLE_DISK"\nspundown="1"\ntemp="*"\n',
      }),
    );
    expect(disk?.temperatureCelsius).toBeNull();
    expect(disk?.spunDown).toBe(true);
  });
});

describe('capabilities', () => {
  test('GET /v1/capabilities reports every feature as available', async () => {
    const { app, devices } = await createHarness(fixtures);
    const { token } = await devices.add('Phone', 'viewer');
    const response = await app.inject({
      url: '/v1/capabilities',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      apiVersion: '1',
      agentVersion: '0.1.0',
      features: [
        { id: 'system', available: true },
        { id: 'array', available: true },
        { id: 'disks', available: true },
        { id: 'docker', available: true },
        { id: 'vms', available: true },
        { id: 'hardware', available: true },
        { id: 'notifications', available: true },
      ],
    });
  });

  test('a broken source disables only its own feature, with a reason', async () => {
    const { features } = await getCapabilities({
      source: withOverrides({
        '/proc/meminfo': 'garbage',
        '/var/local/emhttp/var.ini': Object.assign(new Error(), { code: 'ENOENT' }),
        '/var/local/emhttp/disks.ini': Object.assign(new Error(), { code: 'EACCES' }),
      }),
      // No _docker directory there: as when Docker is disabled.
      docker: createFixtureDocker(tmpdir()),
      virsh: createFixtureVirsh(tmpdir()),
    });
    expect(features).toEqual([
      { id: 'system', available: false, reason: 'invalid' },
      { id: 'array', available: false, reason: 'missing' },
      { id: 'disks', available: false, reason: 'unreadable' },
      { id: 'docker', available: false, reason: 'missing' },
      { id: 'vms', available: false, reason: 'missing' },
      { id: 'hardware', available: true },
      { id: 'notifications', available: true },
    ]);
  });
});

describe('app', () => {
  test('request bodies are limited to 1 MB', async () => {
    const { app } = await createHarness(fixtures);
    await app.ready();
    expect(app.initialConfig.bodyLimit).toBe(1024 * 1024);
  });

  test('committed OpenAPI contract matches the code', async () => {
    const { app } = await createHarness(fixtures);
    await app.ready();
    const committed = readFileSync(
      new URL('../../contract/openapi.json', import.meta.url),
      'utf8',
    );
    expect(JSON.parse(committed)).toEqual(JSON.parse(JSON.stringify(app.swagger())));
  });

  test('listens on loopback unless asked otherwise', () => {
    expect(loadConfig([]).host).toBe('127.0.0.1');
  });

  test('rejects an invalid port', () => {
    for (const port of ['0', '65536', 'abc', '']) {
      expect(() => loadConfig(['--port', port])).toThrow('Invalid --port');
    }
  });
});
