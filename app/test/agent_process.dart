import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:unraid_app/core/pairing_invite.dart';

/// The real agent (built in `../agent`), on loopback with its own state.
class AgentProcess {
  AgentProcess._(this.stateDir, this.port, this._socket, this._process);

  static const _agentDir = '../agent';
  static var _count = 0;

  final Directory stateDir;
  final int port;
  final String _socket;
  final Process _process;

  static Future<AgentProcess> start({int? port}) async {
    final stateDir = await Directory.systemTemp.createTemp('unraid-agent-');
    final chosen = port ?? await _freePort();
    final name = 'unraid-agent-test-$pid-${_count++}';
    final socket = Platform.isWindows
        ? r'\\.\pipe\'
              '$name'
        : '${stateDir.path}/$name.sock';
    final process = await Process.start('node', [
      'dist/main.js',
      ...['--root', 'test/fixtures/unraid-7'],
      ...['--state', stateDir.path],
      ...['--port', '$chosen'],
      ...['--admin-socket', socket],
    ], workingDirectory: _agentDir);
    final ready = Completer<void>();
    final log = StringBuffer();
    void read(String line) {
      log.writeln(line);
      if (line.startsWith('Certificate') && !ready.isCompleted) ready.complete();
    }

    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(utf8.decoder).transform(const LineSplitter()).listen(read);
    }
    unawaited(
      process.exitCode.then((code) {
        if (!ready.isCompleted) ready.completeError('Agent exited with $code:\n$log');
      }),
    );
    await ready.future.timeout(const Duration(seconds: 15));
    return AgentProcess._(stateDir, chosen, socket, process);
  }

  static Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<PairingInvite> invite(String role) async {
    final output = await _cli(['pair', '--host', '127.0.0.1', '--role', role]);
    return PairingInvite.tryParse(RegExp(r'unraid-agent:\S+').firstMatch(output)![0]!)!;
  }

  Future<void> revoke(String id) => _cli(['revoke', id]);

  Future<String> _cli(List<String> args) async {
    final result = await Process.run(
      'node',
      ['dist/cli.js', ...args, '--admin-socket', _socket],
      workingDirectory: _agentDir,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    return result.stdout as String;
  }

  Future<void> stop() async {
    _process.kill();
    await _process.exitCode;
    await stateDir.delete(recursive: true);
  }
}
