import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'docker.dart';
import 'monitoring.dart';
import 'pairing_invite.dart';
import 'pinned_http.dart';
import 'server_profile.dart';
import 'vms.dart';

/// The agent answered, but not with success.
class AgentException implements Exception {
  const AgentException(this.statusCode);

  final int statusCode;

  bool get isUnauthorized => statusCode == HttpStatus.unauthorized;

  @override
  String toString() => 'AgentException($statusCode)';
}

class Feature {
  const Feature({required this.id, required this.available, this.reason});

  factory Feature.fromJson(Map<String, dynamic> json) => Feature(
    id: json['id'] as String,
    available: json['available'] as bool,
    reason: json['reason'] as String?,
  );

  final String id;
  final bool available;
  final String? reason;
}

class Capabilities {
  const Capabilities({required this.agentVersion, required this.features});

  factory Capabilities.fromJson(Map<String, dynamic> json) => Capabilities(
    agentVersion: json['agentVersion'] as String,
    features: [
      for (final feature in json['features'] as List)
        Feature.fromJson(feature as Map<String, dynamic>),
    ],
  );

  final String agentVersion;
  final List<Feature> features;
}

/// Talks to one agent, always over its pinned certificate.
class AgentClient {
  AgentClient(ServerProfile server)
    : _url = server.url,
      _authorization = 'Bearer ${server.token}',
      _http = createPinnedHttpClient(server.fingerprint);

  AgentClient._invited(PairingInvite invite)
    : _url = invite.url,
      _authorization = 'Pairing ${invite.code}',
      _http = createPinnedHttpClient(invite.fingerprint);

  static const _timeout = Duration(seconds: 15);
  static const _maxBodyBytes = 1024 * 1024;

  final Uri _url;
  final String _authorization;
  final HttpClient _http;

  /// Exchanges a pairing code for a device token.
  static Future<ServerProfile> pair(
    PairingInvite invite, {
    required String deviceName,
    required String serverName,
  }) async {
    final client = AgentClient._invited(invite);
    try {
      final json = await client._send<Json>('POST', '/v1/pair', body: {'deviceName': deviceName});
      return ServerProfile(
        id: json['deviceId'] as String,
        name: serverName,
        url: invite.url,
        fingerprint: invite.fingerprint,
        role: Role.values.byName(json['role'] as String),
        token: json['token'] as String,
      );
    } finally {
      client.close();
    }
  }

  Future<Capabilities> capabilities() async =>
      Capabilities.fromJson(await _send('GET', '/v1/capabilities'));

  Future<SystemSnapshot> system() async =>
      SystemSnapshot.fromJson(await _send('GET', '/v1/system'));

  Future<Hardware> hardware() async => Hardware.fromJson(await _send('GET', '/v1/hardware'));

  Future<ServerNotifications> notifications() async =>
      ServerNotifications.fromJson(await _send('GET', '/v1/notifications'));

  Future<ArrayStatus> array() async => ArrayStatus.fromJson(await _send('GET', '/v1/array'));

  Future<List<Disk>> disks() async => [
    for (final disk in await _send<List<dynamic>>('GET', '/v1/disks')) Disk.fromJson(disk as Json),
  ];

  /// Runs smartctl on the server unless emhttp says the disk is asleep.
  Future<SmartReport> smart(String slot) async =>
      SmartReport.fromJson(await _send('GET', '/v1/disks/${Uri.encodeComponent(slot)}/smart'));

  Future<List<DockerContainer>> containers() async => [
    for (final container in await _send<List<dynamic>>('GET', '/v1/containers'))
      DockerContainer.fromJson(container as Json),
  ];

  /// Operators only; the agent audits it.
  Future<ActionResult> containerAction(String name, ContainerAction action) async =>
      ActionResult.fromJson(
        await _send(
          'POST',
          '/v1/containers/${Uri.encodeComponent(name)}/${action.name}',
          // Stopping waits up to ten seconds for a clean exit.
          timeout: const Duration(seconds: 30),
        ),
      );

  Future<List<Vm>> vms() async => [
    for (final vm in await _send<List<dynamic>>('GET', '/v1/vms')) Vm.fromJson(vm as Json),
  ];

  /// The picture of a VM icon the agent named; at most half a megabyte.
  Future<Uint8List> vmIcon(String file) => _exchangeBytes(
    'GET',
    '/v1/vms/icons/${Uri.encodeComponent(file)}',
    null,
    512 * 1024,
  ).timeout(_timeout);

  /// Operators only; the agent audits it. Forcing off is sent confirmed: the
  /// app asks the person first.
  Future<VmActionResult> vmAction(String uuid, VmAction action) async => VmActionResult.fromJson(
    await _send(
      'POST',
      '/v1/vms/${Uri.encodeComponent(uuid)}/${action.name}'
          '${action == VmAction.forceStop ? '?confirm=true' : ''}',
      // virsh may take 25 s, as with a VM that has a GPU passed through.
      timeout: const Duration(seconds: 45),
    ),
  );

  /// Operators only: logs may print secrets. The agent audits every read.
  Future<ContainerLogs> containerLogs(String name, {int tail = 200}) async =>
      ContainerLogs.fromJson(
        await _send(
          'GET',
          '/v1/containers/${Uri.encodeComponent(name)}/logs?tail=$tail',
          maxBytes: 8 * 1024 * 1024,
        ),
      );

  /// The live channel, over the same pinned certificate as every request.
  Future<WebSocket> events() => WebSocket.connect(
    _url.replace(scheme: 'wss', path: '/v1/events').toString(),
    headers: {HttpHeaders.authorizationHeader: _authorization},
    customClient: _http,
  ).timeout(_timeout);

  void close() => _http.close(force: true);

  Future<T> _send<T extends Object>(
    String method,
    String path, {
    Object? body,
    Duration timeout = _timeout,
    int maxBytes = _maxBodyBytes,
  }) => _exchange(method, path, body, maxBytes).timeout(timeout).then((value) => value as T);

  Future<Object?> _exchange(String method, String path, Object? body, int maxBytes) async =>
      jsonDecode(utf8.decode(await _exchangeBytes(method, path, body, maxBytes)));

  Future<Uint8List> _exchangeBytes(String method, String path, Object? body, int maxBytes) async {
    final request = await _http.openUrl(method, _url.resolve(path));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, _authorization);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode > 299) {
      unawaited(response.drain<void>().catchError((Object _) {}));
      throw AgentException(response.statusCode);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw const FormatException('Response too large');
    }
    return bytes.takeBytes();
  }
}
