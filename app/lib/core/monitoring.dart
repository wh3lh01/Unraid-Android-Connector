/// What the agent reports about the machine, its array and its disks.
library;

typedef Json = Map<String, dynamic>;

int? _int(Object? value) => value is num ? value.toInt() : null;
double? _double(Object? value) => value is num ? value.toDouble() : null;
DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

class NetworkRate {
  const NetworkRate({required this.name, this.rxBytesPerSecond, this.txBytesPerSecond});

  factory NetworkRate.fromJson(Json json) => NetworkRate(
    name: json['name'] as String,
    rxBytesPerSecond: _int(json['rxBytesPerSecond']),
    txBytesPerSecond: _int(json['txBytesPerSecond']),
  );

  final String name;
  final int? rxBytesPerSecond;
  final int? txBytesPerSecond;
}

class SystemSnapshot {
  const SystemSnapshot({
    required this.uptime,
    required this.cores,
    required this.cpuPercent,
    required this.memoryTotalBytes,
    required this.memoryUsedBytes,
    required this.load,
    required this.network,
  });

  factory SystemSnapshot.fromJson(Json json) {
    final cpu = json['cpu'] as Json;
    final memory = json['memory'] as Json;
    final load = json['load'] as Json;
    return SystemSnapshot(
      uptime: Duration(seconds: _int(json['uptimeSeconds']) ?? 0),
      cores: _int(cpu['cores']) ?? 0,
      cpuPercent: _double(cpu['usagePercent']),
      memoryTotalBytes: _int(memory['totalBytes']) ?? 0,
      memoryUsedBytes: _int(memory['usedBytes']) ?? 0,
      load: [
        for (final key in ['one', 'five', 'fifteen']) _double(load[key]) ?? 0,
      ],
      network: [for (final entry in json['network'] as List) NetworkRate.fromJson(entry as Json)],
    );
  }

  final Duration uptime;
  final int cores;

  /// Null until the agent has two readings to compare.
  final double? cpuPercent;
  final int memoryTotalBytes;
  final int memoryUsedBytes;

  /// 1, 5 and 15 minutes.
  final List<double> load;
  final List<NetworkRate> network;
}

enum ParityStatus { idle, running, paused }

class ArrayStatus {
  const ArrayStatus({
    required this.mdState,
    required this.parityStatus,
    this.version,
    this.parityAction,
    this.progressPercent,
    this.speedBytesPerSecond,
    this.remaining,
    this.lastCheckStarted,
    this.lastCheckFinished,
    this.lastCheckErrors,
    this.lastCheckExitCode,
  });

  factory ArrayStatus.fromJson(Json json) {
    final parity = json['parity'] as Json;
    final last = json['lastParityCheck'] as Json;
    final remaining = _int(parity['remainingSeconds']);
    return ArrayStatus(
      version: json['version'] as String?,
      mdState: json['mdState'] as String,
      parityStatus: ParityStatus.values.byName(parity['status'] as String),
      parityAction: parity['action'] as String?,
      progressPercent: _double(parity['progressPercent']),
      speedBytesPerSecond: _int(parity['speedBytesPerSecond']),
      remaining: remaining == null ? null : Duration(seconds: remaining),
      lastCheckStarted: _date(last['startedAt']),
      lastCheckFinished: _date(last['finishedAt']),
      lastCheckErrors: _int(last['errors']),
      lastCheckExitCode: _int(last['exitCode']),
    );
  }

  final String? version;
  final String mdState;
  final ParityStatus parityStatus;
  final String? parityAction;
  final double? progressPercent;
  final int? speedBytesPerSecond;
  final Duration? remaining;
  final DateTime? lastCheckStarted;
  final DateTime? lastCheckFinished;
  final int? lastCheckErrors;
  final int? lastCheckExitCode;

  bool get isStarted => mdState == 'STARTED';
}

class Filesystem {
  const Filesystem({
    required this.type,
    required this.sizeBytes,
    required this.usedBytes,
    required this.freeBytes,
  });

  factory Filesystem.fromJson(Json json) => Filesystem(
    type: json['type'] as String,
    sizeBytes: _int(json['sizeBytes']) ?? 0,
    usedBytes: _int(json['usedBytes']) ?? 0,
    freeBytes: _int(json['freeBytes']) ?? 0,
  );

  final String type;
  final int sizeBytes;
  final int usedBytes;
  final int freeBytes;

  double get usedFraction => sizeBytes > 0 ? usedBytes / sizeBytes : 0;
}

class Disk {
  const Disk({
    required this.slot,
    required this.id,
    required this.spunDown,
    this.device,
    this.type,
    this.status,
    this.transport,
    this.rotational,
    this.sizeBytes,
    this.temperatureCelsius,
    this.errors,
    this.filesystem,
  });

  factory Disk.fromJson(Json json) => Disk(
    slot: json['slot'] as String,
    id: json['id'] as String,
    device: json['device'] as String?,
    type: json['type'] as String?,
    status: json['status'] as String?,
    transport: json['transport'] as String?,
    rotational: json['rotational'] as bool?,
    sizeBytes: _int(json['sizeBytes']),
    spunDown: json['spunDown'] as bool? ?? false,
    temperatureCelsius: _int(json['temperatureCelsius']),
    errors: _int(json['errors']),
    filesystem: json['filesystem'] == null ? null : Filesystem.fromJson(json['filesystem'] as Json),
  );

  final String slot;
  final String id;
  final String? device;

  /// Parity, Data, Cache (every pool) or Flash.
  final String? type;
  final String? status;
  final String? transport;
  final bool? rotational;
  final int? sizeBytes;
  final bool spunDown;
  final int? temperatureCelsius;
  final int? errors;
  final Filesystem? filesystem;

  bool get isHealthy => status == null || status == 'DISK_OK';
}

enum SmartState { ok, skipped, standby, unavailable, unsupported }

class SmartAttribute {
  const SmartAttribute({
    required this.id,
    required this.name,
    required this.raw,
    this.value,
    this.worst,
    this.threshold,
    this.failed,
  });

  factory SmartAttribute.fromJson(Json json) => SmartAttribute(
    id: _int(json['id']) ?? 0,
    name: json['name'] as String,
    value: _int(json['value']),
    worst: _int(json['worst']),
    threshold: _int(json['threshold']),
    raw: json['raw'] as String,
    failed: json['failed'] as String?,
  );

  final int id;
  final String name;
  final int? value;
  final int? worst;
  final int? threshold;
  final String raw;

  /// `now` or `past` when the value reached its threshold.
  final String? failed;
}

class SmartReport {
  const SmartReport({
    required this.state,
    required this.checkedAt,
    required this.exitFlags,
    required this.attributes,
    this.passed,
    this.exitCode,
    this.temperatureCelsius,
    this.powerOnHours,
    this.nvmePercentageUsed,
    this.nvmeMediaErrors,
    this.nvmeCriticalWarning,
  });

  factory SmartReport.fromJson(Json json) {
    final nvme = json['nvme'] as Json?;
    return SmartReport(
      state: SmartState.values.byName(json['state'] as String),
      checkedAt: _date(json['checkedAt']) ?? DateTime.now(),
      passed: json['passed'] as bool?,
      exitCode: _int(json['exitCode']),
      exitFlags: [for (final flag in json['exitFlags'] as List) flag as String],
      temperatureCelsius: _double(json['temperatureCelsius']),
      powerOnHours: _int(json['powerOnHours']),
      attributes: [
        for (final entry in json['attributes'] as List) SmartAttribute.fromJson(entry as Json),
      ],
      nvmePercentageUsed: _int(nvme?['percentageUsed']),
      nvmeMediaErrors: _int(nvme?['mediaErrors']),
      nvmeCriticalWarning: _int(nvme?['criticalWarning']),
    );
  }

  final SmartState state;
  final DateTime checkedAt;
  final bool? passed;
  final int? exitCode;
  final List<String> exitFlags;
  final double? temperatureCelsius;
  final int? powerOnHours;
  final List<SmartAttribute> attributes;
  final int? nvmePercentageUsed;
  final int? nvmeMediaErrors;
  final int? nvmeCriticalWarning;

  /// smartctl's own verdict, or an attribute at its threshold right now.
  bool get isFailing =>
      passed == false ||
      exitFlags.contains('diskFailing') ||
      exitFlags.contains('prefailAttributeFailing') ||
      (nvmeCriticalWarning ?? 0) != 0;
}
