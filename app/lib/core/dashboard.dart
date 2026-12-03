import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'live.dart';
import 'monitoring.dart';
import 'servers.dart';

export 'live.dart' show isFinal;

/// The latest of everything the live channel sent, kept across reconnections.
class Dashboard implements LiveState<Dashboard> {
  const Dashboard({
    required this.capabilities,
    this.system,
    this.array,
    this.disks,
    this.connected = true,
  });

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

/// Live figures for one server.
final dashboardProvider = StreamProvider.autoDispose.family<Dashboard, String>(
  (ref, id) => liveUpdates<Dashboard>(
    ref,
    id,
    (capabilities, previous) => Dashboard(
      capabilities: capabilities,
      system: previous?.system,
      array: previous?.array,
      disks: previous?.disks,
    ),
  ),
);

/// One SMART reading; asking again (pull to refresh) runs it again.
final smartProvider = FutureProvider.autoDispose.family<SmartReport, (String, String)>((
  ref,
  key,
) async {
  final (id, slot) = key;
  final server = ref.watch(serverProvider(id));
  if (server == null) throw StateError('Server removed');
  final client = AgentClient(server);
  ref.onDispose(client.close);
  return client.smart(slot);
});
