import { request } from 'node:http';
import { parseArgs } from 'node:util';
import qrcode from 'qrcode-generator';

import { DEFAULT_ADMIN_SOCKET } from './config.ts';

const USAGE = `Usage:
  cli pair --host <address> [--role viewer|operator]
  cli devices
  cli revoke <device id>
Options:
  --admin-socket <path>`;

function call(socketPath: string, method: string, path: string, body?: object): Promise<string> {
  return new Promise((resolve, reject) => {
    const outgoing = request(
      { socketPath, method, path, headers: body ? { 'content-type': 'application/json' } : {} },
      (response) => {
        let text = '';
        response.setEncoding('utf8');
        response.on('data', (chunk: string) => (text += chunk));
        response.on('error', reject);
        response.on('end', () => {
          if ((response.statusCode ?? 500) < 400) resolve(text);
          else reject(new Error((JSON.parse(text) as { message: string }).message));
        });
      },
    );
    outgoing.on('error', reject);
    outgoing.end(body && JSON.stringify(body));
  });
}

async function run(argv: readonly string[]): Promise<void> {
  const { values, positionals } = parseArgs({
    args: [...argv],
    allowPositionals: true,
    options: {
      host: { type: 'string' },
      role: { type: 'string', default: 'viewer' },
      'admin-socket': { type: 'string', default: DEFAULT_ADMIN_SOCKET },
    },
  });
  const socket = values['admin-socket'];
  const [command, id] = positionals;

  if (command === 'pair' && values.host) {
    const { uri, expiresAt } = JSON.parse(
      await call(socket, 'POST', '/pairing', { host: values.host, role: values.role }),
    ) as { uri: string; expiresAt: string };
    const qr = qrcode(0, 'M');
    qr.addData(uri);
    qr.make();
    console.log(`${qr.createASCII(1, 2)}\n${uri}\nExpires at ${expiresAt}`);
  } else if (command === 'devices') {
    console.table(JSON.parse(await call(socket, 'GET', '/devices')));
  } else if (command === 'revoke' && id) {
    await call(socket, 'DELETE', `/devices/${encodeURIComponent(id)}`);
    console.log('Revoked');
  } else {
    throw new Error(USAGE);
  }
}

try {
  await run(process.argv.slice(2));
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}
