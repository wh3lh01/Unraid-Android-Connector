import type { CommandResult, CommandRunner } from './command.ts';
import { InvalidSourceError } from './file-source.ts';

/**
 * VMs through `virsh`, run without a shell. Only lists, `domstats` and
 * Unraid's own metadata element (the template and its icon) are read: never
 * `dumpxml`, which holds VNC passwords and disk paths. Domains are always
 * named by UUID, so a VM name never reaches an argument list.
 */
export interface Virsh {
  run(args: readonly string[], timeoutMs: number): Promise<CommandResult>;
}

export const VIRSH = '/usr/bin/virsh';

export function createVirsh(commands: CommandRunner): Virsh {
  return { run: (args, timeoutMs) => commands.run(VIRSH, args, timeoutMs) };
}

/** libvirt is not running: the VM manager is disabled or the array stopped. */
export class LibvirtUnavailableError extends Error {}

/** virsh ran and refused, e.g. starting a VM whose device is missing. */
export class LibvirtRefusedError extends Error {}

export const VM_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export type VmState =
  | 'running'
  | 'blocked'
  | 'paused'
  | 'shuttingDown'
  | 'shutoff'
  | 'crashed'
  | 'suspended'
  | 'unknown';

/** `virDomainState` numbering. */
const STATES: Record<string, VmState> = {
  '1': 'running',
  '2': 'blocked',
  '3': 'paused',
  '4': 'shuttingDown',
  '5': 'shutoff',
  '6': 'crashed',
  '7': 'suspended',
};

export interface Vm {
  readonly uuid: string;
  readonly name: string;
  readonly state: VmState;
  readonly autostart: boolean;
  readonly vcpus: number | null;
  readonly memoryBytes: number | null;
  /** The file name of the icon chosen in Unraid's VM manager. */
  readonly icon: string | null;
}

export interface VmSample {
  readonly uuid: string;
  readonly cpuNs: number;
  readonly vcpus: number;
  readonly memoryBytes: number | null;
}

const READ_TIMEOUT_MS = 10 * 1000;

async function read(virsh: Virsh, args: readonly string[]): Promise<string> {
  let result: CommandResult;
  try {
    result = await virsh.run(args, READ_TIMEOUT_MS);
  } catch (cause) {
    throw new LibvirtUnavailableError(`virsh could not run: ${String(cause)}`);
  }
  // virsh exits 1 when it cannot reach libvirtd.
  if (result.exitCode !== 0) throw new LibvirtUnavailableError(`virsh exited ${result.exitCode}`);
  return result.stdout;
}

/** `uuid name` per line; names may hold spaces. */
export function parseUuidNames(text: string): Map<string, string> {
  const names = new Map<string, string>();
  for (const line of text.split('\n')) {
    const match = /^([0-9a-f-]{36}) (.+)$/.exec(line.trimEnd());
    if (match && VM_UUID.test(match[1]!)) names.set(match[1]!, match[2]!);
  }
  return names;
}

/** `Domain: 'name'` blocks of `key=value` lines, by domain name. */
export function parseDomstats(text: string): Map<string, Map<string, string>> {
  const domains = new Map<string, Map<string, string>>();
  let current: Map<string, string> | null = null;
  for (const line of text.split('\n')) {
    const header = /^Domain: '(.*)'\s*$/.exec(line);
    if (header) {
      current = new Map();
      domains.set(header[1]!, current);
      continue;
    }
    const field = /^\s+([\w.]+)=(.*)$/.exec(line);
    if (field && current) current.set(field[1]!, field[2]!.trim());
  }
  return domains;
}

const int = (value: string | undefined): number | null => {
  if (value === undefined || !/^\d+$/.test(value)) return null;
  const parsed = Number(value);
  return Number.isSafeInteger(parsed) ? parsed : null;
};

const STATS_ARGS = ['--raw', '--state', '--cpu-total', '--balloon', '--vcpu'];

/** An icon in the VM manager's folder: a plain file name, never a path. */
export const VM_ICON = /^\w[\w .()+-]{0,100}\.(?:png|jpe?g)$/i;

/**
 * The namespace of Unraid's `<vmtemplate>` element: `http://unraid` from Unraid 7's
 * VM manager, a bare `unraid` in VMs saved by older ones.
 */
const UNRAID_NAMESPACES = ['http://unraid', 'unraid'];

/** `<vmtemplate name="Windows 11" iconold="windows.png" icon="windows11.png" os="…"/>` */
export function parseVmIcon(text: string): string | null {
  const icon = /\bicon=(["'])([^"'<>]*)\1/.exec(text)?.[2];
  return icon && VM_ICON.test(icon) ? icon : null;
}

/** An icon is chosen when the VM is created; it is asked for again now and then. */
const ICON_KEEP_MS = 10 * 60 * 1000;
const icons = new WeakMap<Virsh, Map<string, { at: number; icon: Promise<string | null> }>>();

function vmIcon(virsh: Virsh, uuid: string): Promise<string | null> {
  let kept = icons.get(virsh);
  if (!kept) icons.set(virsh, (kept = new Map()));
  const at = Date.now();
  const known = kept.get(uuid);
  if (known && at - known.at < ICON_KEEP_MS) return known.icon;
  const icon = (async () => {
    for (const uri of UNRAID_NAMESPACES) {
      // A VM made outside the VM manager has no such element: virsh exits 1,
      // or prints nothing when it was saved under the other namespace.
      const result = await virsh
        .run(['metadata', '--domain', uuid, '--uri', uri], READ_TIMEOUT_MS)
        .catch(() => null);
      const found = result?.exitCode === 0 ? parseVmIcon(result.stdout) : null;
      if (found) return found;
    }
    return null;
  })();
  kept.set(uuid, { at, icon });
  return icon;
}

export async function listVms(virsh: Virsh): Promise<Vm[]> {
  const [names, autostart, stats] = await Promise.all([
    read(virsh, ['list', '--all', '--uuid', '--name']).then(parseUuidNames),
    read(virsh, ['list', '--all', '--autostart', '--uuid']),
    read(virsh, ['domstats', ...STATS_ARGS]).then(parseDomstats),
  ]);
  const autostarting = new Set(autostart.split('\n').map((line) => line.trim()));
  const iconOf = new Map(
    await Promise.all(
      [...names.keys()].map(async (uuid) => [uuid, await vmIcon(virsh, uuid)] as const),
    ),
  );
  const vms: Vm[] = [];
  for (const [uuid, name] of names) {
    const fields = stats.get(name);
    const memoryKiB = int(fields?.get('balloon.maximum'));
    vms.push({
      uuid,
      name,
      state: STATES[fields?.get('state.state') ?? ''] ?? 'unknown',
      autostart: autostarting.has(uuid),
      vcpus: int(fields?.get('vcpu.maximum')) ?? int(fields?.get('vcpu.current')),
      memoryBytes: memoryKiB === null ? null : memoryKiB * 1024,
      icon: iconOf.get(uuid) ?? null,
    });
  }
  if (names.size === 0 && stats.size > 0) throw new InvalidSourceError('virsh list: unreadable');
  return vms.sort((a, b) => a.name.localeCompare(b.name, 'en', { sensitivity: 'base' }));
}

/** CPU time and memory of the running VMs, in one virsh call. */
export async function sampleRunningVms(virsh: Virsh): Promise<VmSample[]> {
  const [names, stats] = await Promise.all([
    read(virsh, ['list', '--all', '--uuid', '--name']).then(parseUuidNames),
    read(virsh, ['domstats', ...STATS_ARGS, '--list-running']).then(parseDomstats),
  ]);
  const uuids = new Map([...names].map(([uuid, name]) => [name, uuid]));
  const samples: VmSample[] = [];
  for (const [name, fields] of stats) {
    const uuid = uuids.get(name);
    const cpuNs = int(fields.get('cpu.time'));
    if (!uuid || cpuNs === null) continue;
    const memoryKiB = int(fields.get('balloon.current'));
    samples.push({
      uuid,
      cpuNs,
      vcpus: int(fields.get('vcpu.current')) ?? 1,
      memoryBytes: memoryKiB === null ? null : memoryKiB * 1024,
    });
  }
  return samples;
}

// ---------------------------------------------------------------------------

export type VmAction = 'start' | 'shutdown' | 'reboot' | 'pause' | 'resume' | 'forceStop';
export const VM_ACTIONS: readonly VmAction[] = [
  'start',
  'shutdown',
  'reboot',
  'pause',
  'resume',
  'forceStop',
];

const COMMANDS: Record<VmAction, string> = {
  start: 'start',
  shutdown: 'shutdown',
  reboot: 'reboot',
  pause: 'suspend',
  resume: 'resume',
  forceStop: 'destroy',
};

/** The states an action makes sense from; elsewhere it changes nothing. */
const FROM: Record<VmAction, readonly VmState[]> = {
  start: ['shutoff', 'crashed'],
  shutdown: ['running', 'blocked'],
  reboot: ['running', 'blocked'],
  pause: ['running', 'blocked'],
  resume: ['paused'],
  forceStop: ['running', 'blocked', 'paused', 'shuttingDown', 'crashed', 'suspended'],
};

/** A VM with an assigned GPU can take a while to start. */
const ACTION_TIMEOUT_MS = 25 * 1000;

/** True when virsh was asked to act; false when the VM already was so. */
export async function runVmAction(virsh: Virsh, vm: Vm, action: VmAction): Promise<boolean> {
  if (!VM_UUID.test(vm.uuid)) throw new InvalidSourceError('Invalid VM UUID');
  if (!FROM[action].includes(vm.state)) return false;
  let result: CommandResult;
  try {
    result = await virsh.run([COMMANDS[action], '--domain', vm.uuid], ACTION_TIMEOUT_MS);
  } catch (cause) {
    throw new LibvirtUnavailableError(`virsh could not run: ${String(cause)}`);
  }
  if (result.exitCode !== 0) throw new LibvirtRefusedError(`virsh ${action} exited ${result.exitCode}`);
  return true;
}
