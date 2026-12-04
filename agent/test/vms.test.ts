import { readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, test } from 'vitest';

import type { CommandRunner } from '../src/adapters/command.ts';
import { createFileSource } from '../src/adapters/file-source.ts';
import {
  createVirsh,
  listVms,
  parseDomstats,
  parseUuidNames,
  VIRSH,
  type Virsh,
} from '../src/adapters/libvirt.ts';
import { createFixtureVirsh } from '../src/adapters/libvirt-fixture.ts';
import { createVmStatsMonitor } from '../src/features/vms.ts';
import { createHarness, FIXTURE_ROOT } from './harness.ts';

const fixtures = createFileSource(FIXTURE_ROOT);
const bearer = (token: string) => ({ authorization: `Bearer ${token}` });
const HOME = '11111111-2222-4333-8444-555555555555';
const GAMING = '22222222-3333-4444-8555-666666666666';
const LAB = '33333333-4444-4555-8666-777777777777';
const ZORIN = '44444444-5555-4666-8777-888888888888';

/** Records every virsh argument list and answers from the fixture. */
function recordingVirsh(): Virsh & { calls: string[][] } {
  const inner = createFixtureVirsh(FIXTURE_ROOT);
  const calls: string[][] = [];
  return {
    calls,
    run(args, timeoutMs) {
      calls.push([...args]);
      return inner.run(args, timeoutMs);
    },
  };
}

describe('virsh parsing', () => {
  test('uuid and name lines keep spaces in names and skip the rest', () => {
    const names = parseUuidNames(
      'e33a76f8-54b7-def1-432e-d9b7f3e0a48a Clusterio VM\n' +
        'not-a-uuid nope\n' +
        '3e1797e7-c482-43a8-b439-501a2b28425f Windows 7 X-Lite by FBConan\n\n',
    );
    expect([...names]).toEqual([
      ['e33a76f8-54b7-def1-432e-d9b7f3e0a48a', 'Clusterio VM'],
      ['3e1797e7-c482-43a8-b439-501a2b28425f', 'Windows 7 X-Lite by FBConan'],
    ]);
  });

  test('domstats blocks, as Unraid 7.2 prints them', () => {
    const stats = parseDomstats(
      "Domain: 'Clusterio VM'\n  state.state=1\n  state.reason=1\n  cpu.time=21625621015000\n" +
        "  balloon.current=4194304\n  vcpu.current=2\n\nDomain: 'it's odd'\n  state.state=5\n",
    );
    expect(stats.get('Clusterio VM')?.get('cpu.time')).toBe('21625621015000');
    expect(stats.get("it's odd")?.get('state.state')).toBe('5');
  });

  test('the real runner calls /usr/bin/virsh with fixed arguments', async () => {
    const seen: { file: string; args: readonly string[] }[] = [];
    const commands: CommandRunner = {
      run: async (file, args) => {
        seen.push({ file, args });
        return { exitCode: 0, stdout: '' };
      },
    };
    await listVms(createVirsh(commands));
    expect(seen.every(({ file }) => file === VIRSH)).toBe(true);
    expect(seen.map(({ args }) => args[0])).toEqual(['list', 'list', 'domstats']);
  });
});

describe('vms', () => {
  test('list: sorted by name, with state, autostart, vCPUs and memory', async () => {
    const vms = await listVms(createFixtureVirsh(FIXTURE_ROOT));
    expect(vms).toEqual([
      {
        uuid: LAB,
        name: "debian's lab",
        state: 'paused',
        autostart: false,
        vcpus: 4,
        memoryBytes: 2 * 1024 ** 3,
        // Its metadata names a path, which is never served.
        icon: null,
      },
      {
        uuid: HOME,
        name: 'Home Server VM',
        state: 'running',
        autostart: true,
        vcpus: 2,
        memoryBytes: 4 * 1024 ** 3,
        icon: 'debian.png',
      },
      expect.objectContaining({ name: 'Windows 11 Gaming', vcpus: 12, icon: 'windows11.png' }),
      // Made outside the VM manager: no metadata.
      expect.objectContaining({ name: 'ZorinOS', state: 'shutoff', icon: null }),
    ]);
  });

  test("icons: Unraid 7's namespace first, then the one older VMs were saved under", async () => {
    const virsh = recordingVirsh();
    await listVms(virsh);
    const asked = (uuid: string) =>
      virsh.calls.filter((args) => args[0] === 'metadata' && args[2] === uuid).map((a) => a[4]);
    // Unraid 7 prints nothing and exits 0 for the wrong one, so both are tried.
    expect(asked(GAMING)).toEqual(['http://unraid']);
    expect(asked(HOME)).toEqual(['http://unraid', 'unraid']);
    expect(asked(ZORIN)).toEqual(['http://unraid', 'unraid']);
    // Asked again only after a while.
    await listVms(virsh);
    expect(asked(GAMING)).toEqual(['http://unraid']);
  });

  test('libvirt not running is "unavailable"', async () => {
    await expect(listVms(createFixtureVirsh(tmpdir()))).rejects.toThrow(/exited 1/);
  });

  test('CPU is a share of the VM own vCPUs, from two readings', async () => {
    let clock = 0;
    const monitor = createVmStatsMonitor(createFixtureVirsh(FIXTURE_ROOT), () => clock);
    expect(await monitor.sample()).toEqual([
      { uuid: HOME, cpuPercent: null, memoryBytes: 4 * 1024 ** 3 },
    ]);
    clock = 2000;
    // 1 s of CPU per reading, over 2 s and 2 vCPUs.
    expect((await monitor.sample())[0]?.cpuPercent).toBe(25);
  });
});

describe('vms http', () => {
  async function setup(virsh: Virsh = createFixtureVirsh(FIXTURE_ROOT)) {
    const harness = await createHarness(fixtures, { virsh });
    const viewer = (await harness.devices.add('Viewer', 'viewer')).token;
    const operator = (await harness.devices.add('Operator', 'operator')).token;
    const act = (token: string, uuid: string, action: string, query = '') =>
      harness.app.inject({
        method: 'POST',
        url: `/v1/vms/${uuid}/${action}${query}`,
        headers: bearer(token),
      });
    return { ...harness, viewer, operator, act };
  }

  test('viewers list and read stats; without a token nothing', async () => {
    const { app, viewer } = await setup();
    expect((await app.inject({ url: '/v1/vms' })).statusCode).toBe(401);
    const vms = await app.inject({ url: '/v1/vms', headers: bearer(viewer) });
    expect(vms.statusCode).toBe(200);
    expect(vms.json()).toHaveLength(4);
    const stats = await app.inject({ url: '/v1/vms/stats', headers: bearer(viewer) });
    expect(stats.json()[0].uuid).toBe(HOME);
  });

  test('a viewer cannot act, and virsh is never asked to', async () => {
    const virsh = recordingVirsh();
    const { viewer, act } = await setup(virsh);
    expect((await act(viewer, HOME, 'shutdown')).statusCode).toBe(403);
    expect(virsh.calls).toEqual([]);
  });

  test('operators act by UUID; repeating changes nothing; all audited', async () => {
    const virsh = recordingVirsh();
    const { operator, act, stateDir } = await setup(virsh);

    const paused = await act(operator, HOME, 'pause');
    expect(paused.json()).toMatchObject({ changed: true, vm: { state: 'paused' } });
    expect((await act(operator, HOME, 'pause')).json().changed).toBe(false);
    expect((await act(operator, HOME, 'resume')).json().vm.state).toBe('running');
    expect((await act(operator, HOME, 'reboot')).json().changed).toBe(true);
    expect((await act(operator, HOME, 'shutdown')).json().vm.state).toBe('shutoff');
    expect((await act(operator, ZORIN, 'start')).json().vm.state).toBe('running');
    expect((await act(operator, LAB, 'resume')).json().changed).toBe(true);

    const actions = virsh.calls.filter((args) => !['list', 'domstats', 'metadata'].includes(args[0]!));
    expect(actions).toEqual([
      ['suspend', '--domain', HOME],
      ['resume', '--domain', HOME],
      ['reboot', '--domain', HOME],
      ['shutdown', '--domain', HOME],
      ['start', '--domain', ZORIN],
      ['resume', '--domain', LAB],
    ]);

    const audit = (await readFile(join(stateDir, 'audit.log'), 'utf8')).trim().split('\n');
    expect(audit.filter((line) => line.includes(`/v1/vms/${HOME}/pause`))).toHaveLength(4);
  });

  test('force stop needs confirm=true', async () => {
    const virsh = recordingVirsh();
    const { operator, act } = await setup(virsh);
    expect((await act(operator, HOME, 'forceStop')).statusCode).toBe(400);
    expect((await act(operator, HOME, 'forceStop', '?confirm=false')).statusCode).toBe(400);
    expect(virsh.calls.some((args) => args[0] === 'destroy')).toBe(false);
    const forced = await act(operator, HOME, 'forceStop', '?confirm=true');
    expect(forced.json()).toMatchObject({ changed: true, vm: { state: 'shutoff' } });
  });

  test('refusals, unknown VMs and bad input', async () => {
    const { operator, act } = await setup();
    expect((await act(operator, GAMING, 'start')).statusCode).toBe(409);
    expect((await act(operator, '99999999-9999-4999-8999-999999999999', 'start')).statusCode).toBe(404);
    expect((await act(operator, 'Clusterio%20VM', 'start')).statusCode).toBe(400);
    expect((await act(operator, HOME, 'undefine')).statusCode).toBe(400);
  });

  test('VM manager off is a 503', async () => {
    const { app, viewer } = await setup(createFixtureVirsh(tmpdir()));
    expect((await app.inject({ url: '/v1/vms', headers: bearer(viewer) })).statusCode).toBe(503);
  });
});
