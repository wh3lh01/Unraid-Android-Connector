import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'containers.dart';
import 'dashboard.dart';
import 'demo.dart';
import 'live.dart';
import 'vms.dart';

/// Everything the full-screen dashboard shows, over one live channel.
class Overview implements LiveState<Overview> {
  const Overview({required this.dashboard, required this.docker, required this.vms});

  /// A new connection, keeping what the last one showed.
  factory Overview.reconnected(Capabilities capabilities, Overview? previous) => Overview(
    dashboard: Dashboard.reconnected(capabilities, previous?.dashboard),
    docker: DockerView(
      capabilities: capabilities,
      containers: previous?.docker.containers,
      stats: previous?.docker.stats ?? const {},
    ),
    vms: VmView(
      capabilities: capabilities,
      vms: previous?.vms.vms,
      stats: previous?.vms.stats ?? const {},
    ),
  );

  final Dashboard dashboard;
  final DockerView docker;
  final VmView vms;

  @override
  Capabilities get capabilities => dashboard.capabilities;

  bool get connected => dashboard.connected;

  @override
  List<String> get topics => [...dashboard.topics, ...docker.topics, ...vms.topics];

  @override
  Overview apply(Object? message) {
    final nextDashboard = dashboard.apply(message);
    final nextDocker = docker.apply(message);
    final nextVms = vms.apply(message);
    if (identical(nextDashboard, dashboard) &&
        identical(nextDocker, docker) &&
        identical(nextVms, vms)) {
      return this;
    }
    return Overview(dashboard: nextDashboard, docker: nextDocker, vms: nextVms);
  }

  @override
  Overview disconnected() => Overview(
    dashboard: dashboard.disconnected(),
    docker: docker.disconnected(),
    vms: vms.disconnected(),
  );
}

/// Live while the full-screen dashboard is open.
final overviewProvider = StreamProvider.autoDispose.family<Overview, String>(
  (ref, id) =>
      (isDemo(id) ? demoOverviewStream(ref) : liveUpdates<Overview>(ref, id, Overview.reconnected))
          .map((overview) {
            if (overview.dashboard.system case final system?) {
              ref.read(systemHistoryProvider(id).notifier).record(system);
            }
            return overview;
          }),
);
