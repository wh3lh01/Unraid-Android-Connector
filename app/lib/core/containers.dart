import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'app_lock.dart' show clockProvider;
import 'demo.dart';
import 'docker.dart';
import 'live.dart';
import 'monitoring.dart';
import 'servers.dart';

/// Containers and their resource use, live.
class DockerView implements LiveState<DockerView> {
  const DockerView({
    required this.capabilities,
    this.containers,
    this.stats = const {},
    this.connected = true,
  });

  @override
  final Capabilities capabilities;
  final List<DockerContainer>? containers;

  /// By container name; only running containers have stats.
  final Map<String, ContainerStats> stats;
  final bool connected;

  bool get available =>
      capabilities.features.any((feature) => feature.id == 'docker' && feature.available);

  DockerContainer? container(String name) =>
      containers?.where((candidate) => candidate.name == name).firstOrNull;

  @override
  List<String> get topics => available ? const ['containers', 'containerStats'] : const [];

  DockerView copyWith({
    List<DockerContainer>? containers,
    Map<String, ContainerStats>? stats,
    bool? connected,
  }) => DockerView(
    capabilities: capabilities,
    containers: containers ?? this.containers,
    stats: stats ?? this.stats,
    connected: connected ?? this.connected,
  );

  @override
  DockerView disconnected() => copyWith(connected: false);

  @override
  DockerView apply(Object? message) {
    if (message is! Json) return this;
    final data = message['data'];
    return switch (message['type']) {
      'containers' when data is List => copyWith(
        containers: [for (final container in data) DockerContainer.fromJson(container as Json)],
      ),
      'containerStats' when data is List => copyWith(
        stats: {
          for (final entry in data)
            if (ContainerStats.fromJson(entry as Json) case final stats) stats.name: stats,
        },
      ),
      _ => this,
    };
  }
}

/// Live while a Docker screen is open; closing them closes the socket, and the
/// agent stops reading stats once nobody listens.
final dockerProvider = StreamProvider.autoDispose.family<DockerView, String>(
  (ref, id) => isDemo(id)
      ? demoDockerStream(ref)
      : liveUpdates<DockerView>(
          ref,
          id,
          (capabilities, previous) => DockerView(
            capabilities: capabilities,
            containers: previous?.containers,
            stats: previous?.stats ?? const {},
          ),
        ),
);

/// The last lines of a container's logs; refreshing asks again.
final containerLogsProvider = FutureProvider.autoDispose
    .family<ContainerLogs, (String, String, int)>((ref, key) async {
      final (id, name, tail) = key;
      if (isDemo(id)) return demoLogs(name, ref.read(clockProvider)());
      final server = ref.watch(serverProvider(id));
      if (server == null) throw StateError('Server removed');
      final client = AgentClient(server);
      ref.onDispose(client.close);
      return client.containerLogs(name, tail: tail);
    });

/// Runs the action, then reconnects the live view so it shows the new state.
Future<ActionResult> runContainerAction(
  WidgetRef ref,
  String id,
  String name,
  ContainerAction action,
) async {
  if (isDemo(id)) return ref.read(demoProvider.notifier).container(name, action);
  final server = ref.read(serverProvider(id));
  if (server == null) throw StateError('Server removed');
  final client = AgentClient(server);
  try {
    return await client.containerAction(name, action);
  } finally {
    client.close();
    ref.invalidate(dockerProvider(id));
  }
}
