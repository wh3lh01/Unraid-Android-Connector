// Builds the Unraid plugin: a package with the agent, its settings page and
// service script, and the .plg that installs it.
//
//   node tools/build-plugin.mjs --base-url <where the package will be served>
//     [--plugin-url <where the .plg will be served>] [--out dist-plugin]
//     [--agent-version 0.7.0] [--plugin-version 2026.12.03.0412]
//
// Run `npm run build` in agent/ first. The release workflow does all of it.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const repo = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const { values } = parseArgs({
  options: {
    'base-url': { type: 'string' },
    'plugin-url': { type: 'string' },
    'support-url': { type: 'string', default: 'https://forums.unraid.net/' },
    out: { type: 'string', default: join(repo, 'dist-plugin') },
    'agent-version': { type: 'string' },
    'plugin-version': { type: 'string' },
  },
});
const baseUrl = values['base-url']?.replace(/\/$/, '');
if (!baseUrl || !/^https?:\/\//.test(baseUrl)) throw new Error('--base-url is required (http or https)');

const manifest = JSON.parse(readFileSync(join(repo, 'agent/package.json'), 'utf8'));
const agentVersion = values['agent-version'] ?? manifest.version;
if (!/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(agentVersion)) throw new Error(`Bad agent version ${agentVersion}`);
// Unraid compares plugin versions as text, so the width is fixed.
const pluginVersion =
  values['plugin-version'] ?? new Date().toISOString().replace(/^(\d+)-(\d+)-(\d+)T(\d+):(\d+).*$/, '$1.$2.$3.$4$5');
if (!/^\d{4}\.\d{2}\.\d{2}\.\d{4}$/.test(pluginVersion)) throw new Error(`Bad plugin version ${pluginVersion}`);

const out = resolve(values.out);
const packageName = `unraid-agent-${pluginVersion}.tgz`;
const pluginUrl = values['plugin-url'] ?? `${baseUrl}/unraid-agent.plg`;
const stage = mkdtempSync(join(tmpdir(), 'unraid-plugin-'));
const npm = process.platform === 'win32' ? 'npm.cmd' : 'npm';

try {
  cpSync(join(repo, 'plugin/root'), stage, { recursive: true });

  const app = join(stage, 'usr/local/unraid-agent');
  cpSync(join(repo, 'agent/dist'), join(app, 'dist'), { recursive: true });
  writeFileSync(join(app, 'package.json'), `${JSON.stringify({ ...manifest, version: agentVersion }, null, 2)}\n`);
  cpSync(join(repo, 'agent/package-lock.json'), join(app, 'package-lock.json'));
  execFileSync(npm, ['ci', '--omit=dev', '--ignore-scripts', '--no-audit', '--no-fund'], {
    cwd: app,
    stdio: 'inherit',
    shell: process.platform === 'win32',
  });

  const page = join(stage, 'usr/local/emhttp/plugins/unraid-agent');
  mkdirSync(join(page, 'js'), { recursive: true });
  cpSync(join(app, 'node_modules/qrcode-generator/dist/qrcode.js'), join(page, 'js/qrcode.js'));

  mkdirSync(out, { recursive: true });
  const packagePath = join(out, packageName);
  // Only our own paths: an entry for etc/ or usr/ would touch the system's.
  execFileSync('tar', [
    '-czf', packagePath, '-C', stage,
    'etc/rc.d/rc.unraid-agent', 'usr/local/unraid-agent', 'usr/local/emhttp/plugins/unraid-agent',
  ]);
  const sha256 = createHash('sha256').update(readFileSync(packagePath)).digest('hex');

  const plg = readFileSync(join(repo, 'plugin/unraid-agent.plg.in'), 'utf8')
    .replaceAll('@PLUGIN_VERSION@', pluginVersion)
    .replaceAll('@AGENT_VERSION@', agentVersion)
    .replaceAll('@PLUGIN_URL@', pluginUrl)
    .replaceAll('@PACKAGE_URL@', `${baseUrl}/${packageName}`)
    .replaceAll('@SHA256@', sha256)
    .replaceAll('@SUPPORT_URL@', values['support-url']);
  if (/@[A-Z_]+@/.test(plg)) throw new Error('Unfilled placeholder in the .plg');
  writeFileSync(join(out, 'unraid-agent.plg'), plg);

  console.log(JSON.stringify({ pluginVersion, agentVersion, package: packagePath, sha256 }, null, 2));
} finally {
  rmSync(stage, { recursive: true, force: true });
}
