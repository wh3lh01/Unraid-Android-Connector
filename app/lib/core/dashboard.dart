import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'app_lock.dart' show clockProvider;
import 'demo.dart';
import 'live.dart';
import 'monitoring.dart';
import 'servers.dart';

export 'live.dart' show isFinal;

/// The last few minutes of system figures, oldest first, for the charts.
class SystemHistory {
  const SystemHistory({
    this.cpu = const [],
    this.memory = const [],
    this.rx = const [],
    this.tx = const [],
  });

  /// The last 90 readings: three minutes at the default pace of two seconds,
  /// 45 seconds at the fastest, three quarters of an hour at the slowest.
  static const length = 90;

  /// Percent.
  final List<double> cpu;

  /// Fraction of the total.
  final List<double> memory;

  /// Bytes per second over every interface.
  final List<double> rx;
  final List<double> tx;

  static List<double> _push(List<double> list, double? value) {
    if (value == null) return list;
    final next = [...list, value];
    return next.length > length ? next.sublist(next.length - length) : next;
  }

  static double? _sum(Iterable<int?> values) {
    final known = values.whereType<int>();
    return known.isEmpty ? null : known.fold<int>(0, (sum, value) => sum + value).toDouble();
  }

  SystemHistory add(SystemSnapshot system) => SystemHistory(
    cpu: _push(cpu, system.cpuPercent),
    memory: _push(
      memory,
      system.memoryTotalBytes > 0 ? system.memoryUsedBytes / system.memoryTotalBytes : null,
    ),
    rx: _push(rx, _sum(system.network.map((link) => link.rxBytesPerSecond))),
    tx: _push(tx, _sum(system.network.map((link) => link.txBytesPerSecond))),
  );
}

/// The latest of everything the live channel sent, kept across reconnections.
class Dashboard implements LiveState<Dashboard> {
  const Dashboard({
    required this.capabilities,
    this.system,
    this.array,
    this.disks,
    this.connected = true,
  });

  /// A new connection, keeping what the last one showed.
  factory Dashboard.reconnected(Capabilities capabilities, Dashboard? previous) => Dashboard(
    capabilities: capabilities,
    system: previous?.system,
    array: previous?.array,
    disks: previous?.disks,
  );

  @override
  final Capabilities capabilities;
  final SystemSnapshot? system;
  final ArrayStatus? array;
  final List<Disk>? disks;

  /// False while the app reconnects; the figures above are then the last seen.
  final bool connected;

  bool has(String feature) =>
      capabilities.features.any((candidate) => candidate.id == feature && candidate.available);

  @override
  List<String> get topics => [
    for (final topic in ['system', 'array', 'disks'])
      if (has(topic)) topic,
  ];

  Dashboard copyWith({
    SystemSnapshot? system,
    ArrayStatus? array,
    List<Disk>? disks,
    bool? connected,
  }) => Dashboard(
    capabilities: capabilities,
    system: system ?? this.system,
    array: array ?? this.array,
    disks: disks ?? this.disks,
    connected: connected ?? this.connected,
  );

  @override
  Dashboard disconnected() => copyWith(connected: false);

  @override
  Dashboard apply(Object? message) {
    if (message is! Json) return this;
    final data = message['data'];
    return switch (message['type']) {
      'system' when data is Json => copyWith(system: SystemSnapshot.fromJson(data)),
      'array' when data is Json => copyWith(array: ArrayStatus.fromJson(data)),
      'disks' when data is List => copyWith(
        disks: [for (final disk in data) Disk.fromJson(disk as Json)],
      ),
      _ => this,
    };
  }
}

/// The charts' history for one server. It outlives the screens, so turning the
/// phone or switching tabs keeps it; every live channel adds its readings.
class SystemHistoryNotifier extends Notifier<SystemHistory> {
  SystemHistoryNotifier(this.serverId);

  final String serverId;
  SystemSnapshot? _last;
  DateTime? _lastAt;

  /// Readings come at least half a second apart; two channels open at once (the
  /// tab under the full-screen dashboard) deliver each one twice within a few
  /// milliseconds, so close ones count once.
  static const _sameReading = Duration(milliseconds: 300);

  @override
  SystemHistory build() => const SystemHistory();

  void record(SystemSnapshot system) {
    if (identical(system, _last)) return;
    _last = system;
    final now = ref.read(clockProvider)();
    final lastAt = _lastAt;
    if (lastAt != null && now.difference(lastAt).abs() < _sameReading) return;
    _lastAt = now;
    state = state.add(system);
  }

  /// Starts over from these readings, oldest first, as the demo does.
  void seed(Iterable<SystemSnapshot> readings) {
    _last = null;
    _lastAt = null;
    state = readings.fold(const SystemHistory(), (history, system) => history.add(system));
  }
}

final systemHistoryProvider = NotifierProvider.family<SystemHistoryNotifier, SystemHistory, String>(
  SystemHistoryNotifier.new,
);

/// Live figures for one server.
final dashboardProvider = StreamProvider.autoDispose.family<Dashboard, String>(
  (ref, id) =>
      (isDemo(id)
              ? demoDashboardStream(ref)
              : liveUpdates<Dashboard>(ref, id, Dashboard.reconnected))
          .map((dashboard) {
            if (dashboard.system case final system?) {
              ref.read(systemHistoryProvider(id).notifier).record(system);
            }
            return dashboard;
          }),
);

/// One SMART reading; asking again (pull to refresh) runs it again.
final smartProvider = FutureProvider.autoDispose.family<SmartReport, (String, String)>((
  ref,
  key,
) async {
  final (id, slot) = key;
  if (isDemo(id)) return demoSmart(slot, ref.read(clockProvider)());
  final server = ref.watch(serverProvider(id));
  if (server == null) throw StateError('Server removed');
  final client = AgentClient(server);
  ref.onDispose(client.close);
  return client.smart(slot);
});
