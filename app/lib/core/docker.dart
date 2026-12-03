/// Containers as the agent reports them. It never sends environment, labels or
/// mounts, so nothing here can hold a secret.
library;

import 'monitoring.dart';

int? _int(Object? value) => value is num ? value.toInt() : null;
double? _double(Object? value) => value is num ? value.toDouble() : null;
DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

enum ContainerState { created, running, paused, restarting, removing, exited, dead, unknown }

enum ContainerHealth { healthy, unhealthy, starting }

enum ContainerAction { start, stop, restart }

class ContainerPort {
  const ContainerPort({required this.privatePort, this.publicPort, required this.protocol});

  factory ContainerPort.fromJson(Json json) => ContainerPort(
    privatePort: _int(json['privatePort']) ?? 0,
    publicPort: _int(json['publicPort']),
    protocol: json['protocol'] as String? ?? 'tcp',
  );

  final int privatePort;
  final int? publicPort;
  final String protocol;
}

class DockerContainer {
  const DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    this.health,
    this.createdAt,
    this.network,
    this.ports = const [],
    this.webUi,
    this.iconUrl,
    this.autostart,
    this.managed = false,
  });

  factory DockerContainer.fromJson(Json json) => DockerContainer(
    id: json['id'] as String,
    name: json['name'] as String,
    image: json['image'] as String? ?? '',
    state: ContainerState.values.asNameMap()[json['state']] ?? ContainerState.unknown,
    status: json['status'] as String? ?? '',
    health: ContainerHealth.values.asNameMap()[json['health']],
    createdAt: _date(json['createdAt']),
    network: json['network'] as String?,
    ports: [for (final port in json['ports'] as List? ?? []) ContainerPort.fromJson(port as Json)],
    webUi: json['webUi'] as String?,
    iconUrl: json['iconUrl'] as String?,
    autostart: json['autostart'] as bool?,
    managed: json['managed'] as bool? ?? false,
  );

  final String id;
  final String name;
  final String image;
  final ContainerState state;
  final String status;
  final ContainerHealth? health;
  final DateTime? createdAt;
  final String? network;
  final List<ContainerPort> ports;

  /// Still holds `[IP]`; see [webUiFor].
  final String? webUi;
  final String? iconUrl;
  final bool? autostart;
  final bool managed;

  bool get isRunning => state == ContainerState.running;

  /// The WebUI on the address this phone reaches the server at.
  Uri? webUiFor(Uri server) {
    final template = webUi;
    if (template == null) return null;
    final uri = Uri.tryParse(template.replaceAll('[IP]', server.host));
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') ? uri : null;
  }
}

class ContainerStats {
  const ContainerStats({
    required this.name,
    this.cpuPercent,
    required this.memoryBytes,
    this.memoryLimitBytes,
    this.rxBytesPerSecond,
    this.txBytesPerSecond,
    this.readBytesPerSecond,
    this.writeBytesPerSecond,
  });

  factory ContainerStats.fromJson(Json json) => ContainerStats(
    name: json['name'] as String,
    cpuPercent: _double(json['cpuPercent']),
    memoryBytes: _int(json['memoryBytes']) ?? 0,
    memoryLimitBytes: _int(json['memoryLimitBytes']),
    rxBytesPerSecond: _int(json['rxBytesPerSecond']),
    txBytesPerSecond: _int(json['txBytesPerSecond']),
    readBytesPerSecond: _int(json['readBytesPerSecond']),
    writeBytesPerSecond: _int(json['writeBytesPerSecond']),
  );

  final String name;

  /// As `docker stats`: 100 is one whole core.
  final double? cpuPercent;
  final int memoryBytes;
  final int? memoryLimitBytes;
  final int? rxBytesPerSecond;
  final int? txBytesPerSecond;
  final int? readBytesPerSecond;
  final int? writeBytesPerSecond;
}

class LogLine {
  const LogLine({required this.isError, this.at, required this.text});

  factory LogLine.fromJson(Json json) => LogLine(
    isError: json['stream'] == 'stderr',
    at: _date(json['at']),
    text: json['text'] as String? ?? '',
  );

  /// Written to stderr.
  final bool isError;
  final DateTime? at;
  final String text;
}

class ContainerLogs {
  const ContainerLogs({required this.lines, required this.truncated});

  factory ContainerLogs.fromJson(Json json) => ContainerLogs(
    lines: [for (final line in json['lines'] as List) LogLine.fromJson(line as Json)],
    truncated: json['truncated'] as bool? ?? false,
  );

  final List<LogLine> lines;
  final bool truncated;
}

class ActionResult {
  const ActionResult({required this.changed, this.container});

  factory ActionResult.fromJson(Json json) => ActionResult(
    changed: json['changed'] as bool,
    container: json['container'] is Json
        ? DockerContainer.fromJson(json['container'] as Json)
        : null,
  );

  /// False when the container already was in that state.
  final bool changed;
  final DockerContainer? container;
}
