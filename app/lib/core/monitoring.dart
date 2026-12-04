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

enum SensorKind { cpu, board, gpu, other }

/// One of the machine's temperature sensors; disks report theirs separately.
class Temperature {
  const Temperature({
    required this.chip,
    required this.kind,
    required this.label,
    required this.celsius,
  });

  factory Temperature.fromJson(Json json) => Temperature(
    chip: json['chip'] as String,
    kind: SensorKind.values.asNameMap()[json['kind']] ?? SensorKind.other,
    label: json['label'] as String,
    celsius: _double(json['celsius']) ?? 0,
  );

  final String chip;
  final SensorKind kind;
  final String label;
  final double celsius;
}

/// Where the memory is: what Unraid's dashboard splits it into. Each part
/// is null where an agent older than 0.9, or the server, cannot tell.
class MemoryParts {
  const MemoryParts({
    this.freeBytes,
    this.cacheBytes,
    this.zfsBytes,
    this.dockerBytes,
    this.vmsBytes,
  });

  final int? freeBytes;
  final int? cacheBytes;
  final int? zfsBytes;
  final int? dockerBytes;
  final int? vmsBytes;

  /// What is left once the rest is counted: Unraid itself, its plugins and
  /// the kernel. Null without the free figure to start from.
  int? systemBytes(int totalBytes) {
    final free = freeBytes;
    if (free == null) return null;
    final rest = [cacheBytes, zfsBytes, dockerBytes, vmsBytes].whereType<int>();
    final system = totalBytes - free - rest.fold<int>(0, (sum, value) => sum + value);
    return system < 0 ? 0 : system;
  }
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
    this.threads = const [],
    this.mhz,
    this.memory = const MemoryParts(),
    this.temperatures = const [],
  });

  factory SystemSnapshot.fromJson(Json json) {
    final cpu = json['cpu'] as Json;
    final memory = json['memory'] as Json;
    final load = json['load'] as Json;
    return SystemSnapshot(
      uptime: Duration(seconds: _int(json['uptimeSeconds']) ?? 0),
      cores: _int(cpu['cores']) ?? 0,
      cpuPercent: _double(cpu['usagePercent']),
      threads: [for (final value in cpu['threads'] as List? ?? const []) _double(value)],
      mhz: _int(cpu['mhz']),
      memoryTotalBytes: _int(memory['totalBytes']) ?? 0,
      memoryUsedBytes: _int(memory['usedBytes']) ?? 0,
      memory: MemoryParts(
        freeBytes: _int(memory['freeBytes']),
        cacheBytes: _int(memory['cacheBytes']),
        zfsBytes: _int(memory['zfsBytes']),
        dockerBytes: _int(memory['dockerBytes']),
        vmsBytes: _int(memory['vmsBytes']),
      ),
      temperatures: [
        for (final entry in json['temperatures'] as List? ?? const [])
          Temperature.fromJson(entry as Json),
      ],
      load: [
        for (final key in ['one', 'five', 'fifteen']) _double(load[key]) ?? 0,
      ],
      network: [for (final entry in json['network'] as List) NetworkRate.fromJson(entry as Json)],
    );
  }

  final Duration uptime;

  /// Logical CPUs.
  final int cores;

  /// Null until the agent has two readings to compare.
  final double? cpuPercent;

  /// Per logical CPU, by number; empty from an agent older than 0.9.
  final List<double?> threads;

  /// The average current clock.
  final int? mhz;
  final int memoryTotalBytes;
  final int memoryUsedBytes;
  final MemoryParts memory;
  final List<Temperature> temperatures;

  /// 1, 5 and 15 minutes.
  final List<double> load;
  final List<NetworkRate> network;

  /// The CPU package, or failing that the hottest CPU sensor.
  Temperature? get cpuTemperature {
    final cpu = temperatures.where((sensor) => sensor.kind == SensorKind.cpu);
    return cpu
            .where(
              (sensor) => RegExp('package|tctl|tdie', caseSensitive: false).hasMatch(sensor.label),
            )
            .firstOrNull ??
        cpu.fold<Temperature?>(
          null,
          (hottest, sensor) =>
              hottest == null || sensor.celsius > hottest.celsius ? sensor : hottest,
        );
  }
}

/// The caches one core sees, in KiB; L3 is usually shared by every core.
class CpuCaches {
  const CpuCaches({this.l1d, this.l1i, this.l2, this.l3});

  final int? l1d;
  final int? l1i;
  final int? l2;
  final int? l3;

  bool get isEmpty => l1d == null && l1i == null && l2 == null && l3 == null;
}

/// The machine itself, which does not change while it runs.
class Hardware {
  const Hardware({
    required this.cpuSockets,
    required this.cpuCores,
    required this.cpuThreads,
    required this.coreThreads,
    required this.memoryTotalBytes,
    this.name,
    this.unraidVersion,
    this.kernel,
    this.cpuModel,
    this.cpuMaxMhz,
    this.cpuMinMhz,
    this.cache = const CpuCaches(),
    this.virtualization,
    this.iommu,
    this.systemVendor,
    this.systemName,
    this.boardVendor,
    this.boardName,
    this.biosVersion,
    this.biosDate,
  });

  factory Hardware.fromJson(Json json) {
    final cpu = json['cpu'] as Json;
    final board = json['board'] as Json;
    final cache = cpu['cacheKiB'];
    final system = json['system'];
    return Hardware(
      name: json['name'] as String?,
      unraidVersion: json['unraidVersion'] as String?,
      kernel: json['kernel'] as String?,
      cpuModel: cpu['model'] as String?,
      cpuSockets: _int(cpu['sockets']) ?? 1,
      cpuCores: _int(cpu['cores']) ?? 0,
      cpuThreads: _int(cpu['threads']) ?? 0,
      cpuMaxMhz: _int(cpu['maxMhz']),
      cpuMinMhz: _int(cpu['minMhz']),
      cache: cache is Json
          ? CpuCaches(
              l1d: _int(cache['l1d']),
              l1i: _int(cache['l1i']),
              l2: _int(cache['l2']),
              l3: _int(cache['l3']),
            )
          : const CpuCaches(),
      virtualization: cpu['virtualization'] as String?,
      iommu: cpu['iommu'] as bool?,
      systemVendor: system is Json ? system['vendor'] as String? : null,
      systemName: system is Json ? system['name'] as String? : null,
      coreThreads: [
        for (final core in cpu['coreThreads'] as List)
          [for (final thread in core as List) _int(thread) ?? 0],
      ],
      boardVendor: board['vendor'] as String?,
      boardName: board['name'] as String?,
      biosVersion: board['biosVersion'] as String?,
      biosDate: board['biosDate'] as String?,
      memoryTotalBytes: _int((json['memory'] as Json)['totalBytes']) ?? 0,
    );
  }

  final String? name;
  final String? unraidVersion;
  final String? kernel;
  final String? cpuModel;
  final int cpuSockets;
  final int cpuCores;
  final int cpuThreads;
  final int? cpuMaxMhz;
  final int? cpuMinMhz;
  final CpuCaches cache;

  /// `VT-x` or `AMD-V`; null when the CPU has neither, or the agent is older than 0.10.
  final String? virtualization;

  /// Devices can be passed through to VMs; null from an agent older than 0.10.
  final bool? iommu;

  /// The whole machine, when its maker named it.
  final String? systemVendor;
  final String? systemName;

  /// Logical CPU numbers per physical core: `[0, 4]` is CPU 0 and its sibling.
  final List<List<int>> coreThreads;
  final String? boardVendor;
  final String? boardName;
  final String? biosVersion;
  final String? biosDate;
  final int memoryTotalBytes;
}

enum Importance { normal, warning, alert, unknown }

/// One of Unraid's notifications or alerts.
class ServerNotification {
  const ServerNotification({
    required this.id,
    required this.event,
    required this.subject,
    required this.description,
    required this.importance,
    this.timestamp,
    this.message,
    this.link,
  });

  factory ServerNotification.fromJson(Json json) => ServerNotification(
    id: json['id'] as String,
    timestamp: _date(json['timestamp']),
    event: json['event'] as String? ?? '',
    subject: json['subject'] as String? ?? '',
    description: json['description'] as String? ?? '',
    message: json['message'] as String?,
    importance: Importance.values.asNameMap()[json['importance']] ?? Importance.unknown,
    link: json['link'] as String?,
  );

  final String id;
  final DateTime? timestamp;
  final String event;
  final String subject;
  final String description;
  final String? message;
  final Importance importance;

  /// A WebUI path, such as `/Main`.
  final String? link;
}

class ServerNotifications {
  const ServerNotifications({this.unread = const [], this.archived = const []});

  factory ServerNotifications.fromJson(Json json) => ServerNotifications(
    unread: [
      for (final entry in json['unread'] as List) ServerNotification.fromJson(entry as Json),
    ],
    archived: [
      for (final entry in json['archived'] as List) ServerNotification.fromJson(entry as Json),
    ],
  );

  /// Newest first.
  final List<ServerNotification> unread;
  final List<ServerNotification> archived;

  /// The most serious unread one, which colours the bell.
  Importance? get worstUnread {
    if (unread.isEmpty) return null;
    if (unread.any((n) => n.importance == Importance.alert)) return Importance.alert;
    if (unread.any((n) => n.importance == Importance.warning)) return Importance.warning;
    return Importance.normal;
  }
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
