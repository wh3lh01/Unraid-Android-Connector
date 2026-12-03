<?php
// Requests from the settings page. The WebGUI login guards this file, and
// Unraid checks the CSRF token of every POST before it runs.
declare(strict_types=1);

const RC = '/etc/rc.d/rc.unraid-agent';
const RUN = '/var/run/unraid-agent';
const STATE = '/boot/config/plugins/unraid-agent';
const CFG = STATE . '/unraid-agent.cfg';
const PACKAGE = '/usr/local/unraid-agent/package.json';

header('Content-Type: application/json');
header('Cache-Control: no-store');

function reply(int $status, array $body): never
{
    http_response_code($status);
    echo json_encode($body);
    exit;
}

/** The agent's admin socket: root only, no login of its own. */
function admin(string $method, string $path, ?array $body = null): array
{
    $curl = curl_init('http://localhost' . $path);
    curl_setopt_array($curl, [
        CURLOPT_UNIX_SOCKET_PATH => RUN . '/admin.sock',
        CURLOPT_CUSTOMREQUEST => $method,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 10,
    ]);
    if ($body !== null) {
        curl_setopt($curl, CURLOPT_POSTFIELDS, json_encode($body));
        curl_setopt($curl, CURLOPT_HTTPHEADER, ['Content-Type: application/json']);
    }
    $text = curl_exec($curl);
    $status = (int) curl_getinfo($curl, CURLINFO_RESPONSE_CODE);
    curl_close($curl);
    if ($text === false || $status === 0) reply(503, ['error' => 'not_running']);
    if ($status >= 400) reply(502, ['error' => 'agent', 'status' => $status]);
    return $text === '' ? [] : (json_decode((string) $text, true) ?? []);
}

/** key="value" lines, as the service script reads them. */
function settings(): array
{
    $values = ['SERVICE' => 'enable', 'HOST' => 'auto', 'PORT' => '8750'];
    foreach (@file(CFG, FILE_IGNORE_NEW_LINES) ?: [] as $line) {
        if (preg_match('/^([A-Z]+)="([^"]*)"$/', $line, $m) && isset($values[$m[1]])) {
            $values[$m[1]] = $m[2];
        }
    }
    return $values;
}

function running(): bool
{
    exec(RC . ' status 2>/dev/null', $output, $code);
    return $code === 0;
}

function fingerprint(): ?string
{
    $pem = @file_get_contents(STATE . '/tls-cert.pem');
    $fp = $pem === false ? false : openssl_x509_fingerprint($pem, 'sha256');
    return $fp === false ? null : strtolower($fp);
}

$action = $_POST['action'] ?? $_GET['action'] ?? '';

switch ($action) {
    case 'status':
        $up = running();
        $package = json_decode((string) @file_get_contents(PACKAGE), true) ?? [];
        $host = trim((string) @file_get_contents(RUN . '/host'));
        reply(200, [
            'running' => $up,
            'version' => $package['version'] ?? null,
            'address' => $up && $host !== '' ? $host . ':' . settings()['PORT'] : null,
            'fingerprint' => fingerprint(),
            'settings' => settings(),
            'devices' => $up && file_exists(RUN . '/admin.sock') ? admin('GET', '/devices') : [],
        ]);

    case 'pair':
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') reply(405, ['error' => 'method']);
        $role = $_POST['role'] ?? '';
        if (!in_array($role, ['viewer', 'operator'], true)) reply(400, ['error' => 'role']);
        $host = trim((string) @file_get_contents(RUN . '/host'));
        if ($host === '') reply(503, ['error' => 'not_running']);
        reply(200, admin('POST', '/pairing', ['host' => $host, 'role' => $role]));

    case 'revoke':
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') reply(405, ['error' => 'method']);
        $id = $_POST['id'] ?? '';
        if (!is_string($id) || !preg_match('/^[A-Za-z0-9-]{1,64}$/', $id)) reply(400, ['error' => 'id']);
        admin('DELETE', '/devices/' . rawurlencode($id));
        reply(200, ['revoked' => $id]);

    case 'settings':
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') reply(405, ['error' => 'method']);
        $service = $_POST['service'] ?? '';
        $host = trim((string) ($_POST['host'] ?? ''));
        $port = (string) ($_POST['port'] ?? '');
        if (!in_array($service, ['enable', 'disable'], true)) reply(400, ['error' => 'service']);
        if ($host !== 'auto' && filter_var($host, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) === false) {
            reply(400, ['error' => 'host']);
        }
        if (!ctype_digit($port) || (int) $port < 1024 || (int) $port > 65535) reply(400, ['error' => 'port']);
        @mkdir(STATE, 0700, true);
        $text = "SERVICE=\"$service\"\nHOST=\"$host\"\nPORT=\"$port\"\n";
        if (file_put_contents(CFG . '.tmp', $text) === false || !rename(CFG . '.tmp', CFG)) {
            reply(500, ['error' => 'write']);
        }
        exec(RC . ($service === 'enable' ? ' restart' : ' stop') . ' 2>&1', $output);
        reply(200, ['running' => running()]);

    case 'restart':
        if ($_SERVER['REQUEST_METHOD'] !== 'POST') reply(405, ['error' => 'method']);
        exec(RC . ' restart 2>&1', $output);
        reply(200, ['running' => running()]);

    default:
        reply(400, ['error' => 'action']);
}
