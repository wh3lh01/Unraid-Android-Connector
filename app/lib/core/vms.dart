/// Virtual machines as the agent reports them, addressed by UUID.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'demo.dart';
import 'live.dart';
import 'monitoring.dart';
import 'servers.dart';

int? _int(Object? value) => value is num ? value.toInt() : null;
double? _double(Object? value) => value is num ? value.toDouble() : null;

enum VmState { running, blocked, paused, shuttingDown, shutoff, crashed, suspended, unknown }

enum VmAction { start, shutdown, reboot, pause, resume, forceStop }

class Vm {
  const Vm({
    required this.uuid,
    required this.name,
    required this.state,
    this.autostart = false,
    this.vcpus,
    this.memoryBytes,
    this.icon,
  });

  factory Vm.fromJson(Json json) => Vm(
    uuid: json['uuid'] as String,
    name: json['name'] as String,
    state: VmState.values.asNameMap()[json['state']] ?? VmState.unknown,
    autostart: json['autostart'] as bool? ?? false,
    vcpus: _int(json['vcpus']),
    memoryBytes: _int(json['memoryBytes']),
    icon: json['icon'] as String?,
  );

  final String uuid;
  final String name;
  final VmState state;
  final bool autostart;
  final int? vcpus;
  final int? memoryBytes;

  /// The file name of the icon chosen in Unraid's VM manager.
  final String? icon;

  bool get isRunning => state == VmState.running || state == VmState.blocked;

  /// The states each action starts from, as the agent checks them.
  bool allows(VmAction action) => switch (action) {
    VmAction.start => state == VmState.shutoff || state == VmState.crashed,
    VmAction.shutdown || VmAction.reboot || VmAction.pause => isRunning,
    VmAction.resume => state == VmState.paused,
    VmAction.forceStop => state != VmState.shutoff && state != VmState.unknown,
  };
}

class VmStats {
  const VmStats({required this.uuid, this.cpuPercent, this.memoryBytes});

  factory VmStats.fromJson(Json json) => VmStats(
    uuid: json['uuid'] as String,
    cpuPercent: _double(json['cpuPercent']),
    memoryBytes: _int(json['memoryBytes']),
  );

  final String uuid;

  /// Of the VM's own vCPUs: 100 is all of them busy.
  final double? cpuPercent;
  final int? memoryBytes;
}

class VmActionResult {
  const VmActionResult({required this.changed, this.vm});

  factory VmActionResult.fromJson(Json json) => VmActionResult(
    changed: json['changed'] as bool,
    vm: json['vm'] is Json ? Vm.fromJson(json['vm'] as Json) : null,
  );

  /// False when the VM was not in a state the action applies to.
  final bool changed;
  final Vm? vm;
}

/// VMs and their resource use, live.
class VmView implements LiveState<VmView> {
  const VmView({
    required this.capabilities,
    this.vms,
    this.stats = const {},
    this.connected = true,
  });

  @override
  final Capabilities capabilities;
  final List<Vm>? vms;

  /// By UUID; only running VMs have stats.
  final Map<String, VmStats> stats;
  final bool connected;

  bool get available =>
      capabilities.features.any((feature) => feature.id == 'vms' && feature.available);

  Vm? vm(String uuid) => vms?.where((candidate) => candidate.uuid == uuid).firstOrNull;

  @override
  List<String> get topics => available ? const ['vms', 'vmStats'] : const [];

  VmView copyWith({List<Vm>? vms, Map<String, VmStats>? stats, bool? connected}) => VmView(
    capabilities: capabilities,
    vms: vms ?? this.vms,
    stats: stats ?? this.stats,
    connected: connected ?? this.connected,
  );

  @override
  VmView disconnected() => copyWith(connected: false);

  @override
  VmView apply(Object? message) {
    if (message is! Json) return this;
    final data = message['data'];
    return switch (message['type']) {
      'vms' when data is List => copyWith(vms: [for (final vm in data) Vm.fromJson(vm as Json)]),
      'vmStats' when data is List => copyWith(
        stats: {
          for (final entry in data)
            if (VmStats.fromJson(entry as Json) case final stats) stats.uuid: stats,
        },
      ),
      _ => this,
    };
  }
}

/// Live while a VM screen is open.
final vmsProvider = StreamProvider.autoDispose.family<VmView, String>(
  (ref, id) => isDemo(id)
      ? demoVmsStream(ref)
      : liveUpdates<VmView>(
          ref,
          id,
          (capabilities, previous) => VmView(
            capabilities: capabilities,
            vms: previous?.vms,
            stats: previous?.stats ?? const {},
          ),
        ),
);

/// Runs the action, then reconnects the live view so it shows the new state.
Future<VmActionResult> runVmAction(WidgetRef ref, String id, String uuid, VmAction action) async {
  if (isDemo(id)) return ref.read(demoProvider.notifier).vm(uuid, action);
  final server = ref.read(serverProvider(id));
  if (server == null) throw StateError('Server removed');
  final client = AgentClient(server);
  try {
    return await client.vmAction(uuid, action);
  } finally {
    client.close();
    ref.invalidate(vmsProvider(id));
  }
}

/// A VM icon's picture, kept while the app runs: there are a few dozen at
/// most and they never change. Null when the agent cannot serve it.
final vmIconProvider = FutureProvider.family<Uint8List?, (String, String)>((ref, key) async {
  final (id, file) = key;
  if (isDemo(id)) return null;
  final server = ref.watch(serverProvider(id));
  if (server == null) return null;
  final client = AgentClient(server);
  try {
    return await client.vmIcon(file);
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
});
