import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/demo.dart';
import '../core/server_profile.dart';
import '../core/servers.dart';
import '../l10n/l10n.dart';
import 'ui.dart';

class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = Palette.of(context);
    final servers = ref.watch(serversProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.serversTitle),
        actions: [
          IconButton(
            tooltip: l10n.appearance,
            onPressed: () => context.push('/appearance'),
            icon: const Icon(Icons.settings_outlined),
          ),
          PopupMenuButton<VoidCallback>(
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: () => openDemo(context, ref),
                child: ListTile(
                  leading: const Icon(Icons.play_circle_outline),
                  title: Text(l10n.tryDemo),
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/pair'),
        icon: const Icon(Icons.qr_code_scanner),
        label: Text(l10n.pairAction),
      ),
      body: switch (servers) {
        AsyncData(value: []) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.dns_outlined, size: 48, color: p.muted),
              const SizedBox(height: 12),
              Text(l10n.noServers, style: TextStyle(color: p.muted)),
              const SizedBox(height: 32),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  l10n.demoHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => openDemo(context, ref),
                icon: const Icon(Icons.play_circle_outline),
                label: Text(l10n.tryDemo),
              ),
            ],
          ),
        ),
        AsyncData(:final value) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            for (final server in value)
              StyledCard(
                onTap: () => context.push('/servers/${server.id}'),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(math.min(14, Design.of(context).radius)),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [p.accent, p.accent3],
                      ),
                    ),
                    child: Icon(Icons.dns, color: p.onAccent),
                  ),
                  title: Text(
                    server.name,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    server.url.authority,
                    style: TextStyle(color: p.muted, fontFeatures: tabular),
                  ),
                  trailing: Pill(switch (server.role) {
                    Role.viewer => l10n.roleViewer,
                    Role.operator => l10n.roleOperator,
                  }, color: server.role == Role.operator ? p.amber : p.accent2),
                ),
              ),
          ],
        ),
        AsyncError() => Center(child: Text(l10n.serversReadFailed)),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// Opens "Tower", the made-up server, from its first figures. Going back
/// leaves it; nothing of it is saved.
void openDemo(BuildContext context, WidgetRef ref) {
  ref.read(demoProvider.notifier).start();
  context.push('/servers/$demoServerId');
}
