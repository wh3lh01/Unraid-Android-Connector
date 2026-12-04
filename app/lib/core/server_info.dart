/// The server's hardware and its notifications.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'demo.dart';
import 'live.dart';
import 'monitoring.dart';
import 'servers.dart';

bool _has(Capabilities capabilities, String feature) =>
    capabilities.features.any((candidate) => candidate.id == feature && candidate.available);

/// Read once per visit; it does not change while the server runs. Null from
/// an agent older than 0.9, which does not serve it.
final hardwareProvider = FutureProvider.autoDispose.family<Hardware?, String>((ref, id) async {
  if (isDemo(id)) return demoHardware();
  final server = ref.watch(serverProvider(id));
  if (server == null) throw StateError('Server removed');
  final client = AgentClient(server);
  ref.onDispose(client.close);
  try {
    return await client.hardware();
  } on AgentException catch (error) {
    if (error.statusCode == 404) return null;
    rethrow;
  }
});

/// Unraid's notifications, live: the agent sends them again when one comes
/// or is dismissed in the WebUI.
class NotificationsView implements LiveState<NotificationsView> {
  const NotificationsView({required this.capabilities, this.notifications, this.connected = true});

  @override
  final Capabilities capabilities;

  /// Null until the first message, and from an agent that does not serve them.
  final ServerNotifications? notifications;
  final bool connected;

  bool get available => _has(capabilities, 'notifications');

  @override
  List<String> get topics => available ? const ['notifications'] : const [];

  @override
  NotificationsView disconnected() =>
      NotificationsView(capabilities: capabilities, notifications: notifications, connected: false);

  @override
  NotificationsView apply(Object? message) {
    if (message is! Json || message['type'] != 'notifications') return this;
    final data = message['data'];
    if (data is! Json) return this;
    return NotificationsView(
      capabilities: capabilities,
      notifications: ServerNotifications.fromJson(data),
    );
  }
}

final notificationsProvider = StreamProvider.autoDispose.family<NotificationsView, String>(
  (ref, id) => isDemo(id)
      ? Stream.value(demoNotifications())
      : liveUpdates<NotificationsView>(
          ref,
          id,
          (capabilities, previous) =>
              NotificationsView(capabilities: capabilities, notifications: previous?.notifications),
        ),
);
