import { resolve } from 'node:path';
import { parseArgs } from 'node:util';

export interface AgentConfig {
  readonly host: string;
  readonly port: number;
  /** Directory standing in for `/`. Points at a fixture tree off-server. */
  readonly rootDir: string;
  /** Persistent state: TLS identity, devices and audit. */
  readonly stateDir: string;
  readonly adminSocket: string;
  /** Docker Engine API; read only when `rootDir` is `/`. */
  readonly dockerSocket: string;
}

/** Loopback unless asked otherwise. */
const DEFAULT_HOST = '127.0.0.1';
const DEFAULT_PORT = 8750;
/** The boot device; everything else outside the array is lost on reboot. */
const DEFAULT_STATE_DIR = '/boot/config/plugins/unraid-agent';

export const DEFAULT_ADMIN_SOCKET =
  process.platform === 'win32'
    ? '\\\\.\\pipe\\unraid-agent'
    : '/var/run/unraid-agent/admin.sock';

export function loadConfig(argv: readonly string[]): AgentConfig {
  const { values } = parseArgs({
    args: [...argv],
    options: {
      host: { type: 'string', default: DEFAULT_HOST },
      port: { type: 'string' },
      root: { type: 'string', default: '/' },
      state: { type: 'string', default: DEFAULT_STATE_DIR },
      'admin-socket': { type: 'string', default: DEFAULT_ADMIN_SOCKET },
      'docker-socket': { type: 'string', default: '/var/run/docker.sock' },
    },
  });

  const port = values.port === undefined ? DEFAULT_PORT : Number(values.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`Invalid --port: ${values.port}`);
  }
  return {
    host: values.host,
    port,
    rootDir: resolve(values.root),
    stateDir: resolve(values.state),
    adminSocket: values['admin-socket'],
    dockerSocket: values['docker-socket'],
  };
}
