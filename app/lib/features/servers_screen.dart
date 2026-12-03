import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/server_profile.dart';
import '../core/servers.dart';
import '../l10n/l10n.dart';

class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final servers = ref.watch(serversProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.serversTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/pair'),
        icon: const Icon(Icons.qr_code_scanner),
        label: Text(l10n.pairAction),
      ),
      body: switch (servers) {
        AsyncData(value: []) => Center(child: Text(l10n.noServers)),
        AsyncData(:final value) => ListView(
          children: [
            for (final server in value)
              ListTile(
                leading: const Icon(Icons.dns),
                title: Text(server.name),
                subtitle: Text(server.url.authority),
                trailing: Text(switch (server.role) {
                  Role.viewer => l10n.roleViewer,
                  Role.operator => l10n.roleOperator,
                }),
                onTap: () => context.push('/servers/${server.id}'),
              ),
          ],
        ),
        AsyncError() => Center(child: Text(l10n.serversReadFailed)),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}
