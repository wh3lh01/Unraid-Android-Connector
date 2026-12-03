import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/agent_client.dart';
import '../core/containers.dart';
import '../core/docker.dart';
import '../core/server_profile.dart';
import '../core/servers.dart';
import '../l10n/l10n.dart';
import 'error_text.dart';
import 'format.dart';
import 'server_screen.dart';

String describeDockerError(AppLocalizations l10n, Object error) => switch (error) {
  AgentException(statusCode: 403) => l10n.viewOnlyDevice,
  AgentException(statusCode: 404) => l10n.dockerContainerGone,
  AgentException(statusCode: 409) => l10n.dockerRefused,
  AgentException(statusCode: 502) => l10n.dockerUnexpected,
  AgentException(statusCode: 503) => l10n.dockerNotRunning,
  _ => describeError(l10n, error),
};

String stateLabel(AppLocalizations l10n, ContainerState state) => switch (state) {
  ContainerState.running => l10n.containerRunning,
  ContainerState.exited => l10n.containerExited,
  ContainerState.created => l10n.containerCreated,
  ContainerState.paused => l10n.containerPaused,
  ContainerState.restarting => l10n.containerRestarting,
  ContainerState.removing => l10n.containerRemoving,
  ContainerState.dead => l10n.containerDead,
  ContainerState.unknown => l10n.stateUnknown,
};

String? healthLabel(AppLocalizations l10n, ContainerHealth? health) => switch (health) {
  ContainerHealth.healthy => l10n.healthHealthy,
  ContainerHealth.unhealthy => l10n.healthUnhealthy,
  ContainerHealth.starting => l10n.healthStarting,
  null => null,
};

Color stateColor(ColorScheme colors, DockerContainer container) {
  if (container.health == ContainerHealth.unhealthy || container.state == ContainerState.dead) {
    return colors.error;
  }
  return switch (container.state) {
    ContainerState.running => Colors.green,
    ContainerState.paused || ContainerState.restarting => colors.tertiary,
    _ => colors.outline,
  };
}

String _statsLine(ContainerStats stats) => [
  if (stats.cpuPercent != null) 'CPU ${formatPercent(stats.cpuPercent!)}',
  formatMemory(stats.memoryBytes),
].join(' · ');

enum _Filter { all, running, stopped }

// ---------------------------------------------------------------------------

class DockerTab extends ConsumerStatefulWidget {
  const DockerTab({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<DockerTab> createState() => _DockerTabState();
}

class _DockerTabState extends ConsumerState<DockerTab> {
  var _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = widget.serverId;
    return liveBody(
      ref.watch(dockerProvider(id)),
      onRetry: () => ref.invalidate(dockerProvider(id)),
      builder: (view) {
        if (!view.available) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(l10n.dockerUnavailable, textAlign: TextAlign.center),
            ),
          );
        }
        final all = view.containers;
        if (all == null) return const Center(child: CircularProgressIndicator());
        final running = all.where((container) => container.isRunning).length;
        final shown = switch (_filter) {
          _Filter.all => all,
          _Filter.running => all.where((container) => container.isRunning).toList(),
          _Filter.stopped => all.where((container) => !container.isRunning).toList(),
        };
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (!view.connected) const ReconnectingBanner(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                l10n.runningCount(running, all.length),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SegmentedButton<_Filter>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: _Filter.all, label: Text(l10n.filterAll)),
                  ButtonSegment(value: _Filter.running, label: Text(l10n.filterRunning)),
                  ButtonSegment(value: _Filter.stopped, label: Text(l10n.filterStopped)),
                ],
                selected: {_filter},
                onSelectionChanged: (selected) => setState(() => _filter = selected.first),
              ),
            ),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.noContainers, textAlign: TextAlign.center),
              )
            else
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  children: [
                    for (final container in shown)
                      ContainerTile(
                        container: container,
                        stats: view.stats[container.name],
                        onTap: () => context.push(
                          '/servers/$id/containers/${Uri.encodeComponent(container.name)}',
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class ContainerIcon extends StatelessWidget {
  const ContainerIcon({required this.container, this.size = 36, super.key});

  final DockerContainer container;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(Icons.widgets_outlined, size: size * 0.8);
    final url = container.iconUrl;
    return SizedBox.square(
      dimension: size,
      child: url == null
          ? fallback
          : ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.network(
                url,
                width: size,
                height: size,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
    );
  }
}

class ContainerTile extends StatelessWidget {
  const ContainerTile({required this.container, this.stats, this.onTap, super.key});

  final DockerContainer container;
  final ContainerStats? stats;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final health = healthLabel(l10n, container.health);
    return ListTile(
      onTap: onTap,
      leading: ContainerIcon(container: container),
      title: Text(container.name, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          '${stateLabel(l10n, container.state)}${health == null ? '' : ' ($health)'}',
          if (container.isRunning && stats != null) _statsLine(stats!),
        ].join(' · '),
      ),
      trailing: Icon(Icons.circle, size: 12, color: stateColor(colors, container)),
    );
  }
}

// ---------------------------------------------------------------------------

class ContainerScreen extends ConsumerStatefulWidget {
  const ContainerScreen({required this.serverId, required this.name, super.key});

  final String serverId;
  final String name;

  @override
  ConsumerState<ContainerScreen> createState() => _ContainerScreenState();
}

class _ContainerScreenState extends ConsumerState<ContainerScreen> {
  ContainerAction? _running;

  String get _id => widget.serverId;

  Future<void> _act(ContainerAction action) async {
    final l10n = context.l10n;
    if (action != ContainerAction.start) {
      final verb = action == ContainerAction.stop ? l10n.stop : l10n.restart;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.actionQuestion(verb, widget.name)),
          content: Text(l10n.containerDowntime),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(verb)),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _running = action);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await runContainerAction(ref, _id, widget.name, action);
      final done = switch (action) {
        ContainerAction.start =>
          result.changed ? l10n.containerStarted : l10n.containerAlreadyRunning,
        ContainerAction.stop =>
          result.changed ? l10n.containerStopped : l10n.containerAlreadyStopped,
        ContainerAction.restart => l10n.containerRestarted,
      };
      messenger.showSnackBar(SnackBar(content: Text(l10n.doneMessage(widget.name, done))));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeDockerError(l10n, error))));
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(serverProvider(_id));
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: server == null
          ? Center(child: Text(context.l10n.serverRemoved))
          : liveBody(
              ref.watch(dockerProvider(_id)),
              onRetry: () => ref.invalidate(dockerProvider(_id)),
              builder: (view) {
                if (view.containers == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                final container = view.container(widget.name);
                if (container == null) {
                  return Center(child: Text(context.l10n.dockerContainerGone));
                }
                return _details(context, server, view, container);
              },
            ),
    );
  }

  Widget _details(
    BuildContext context,
    ServerProfile server,
    DockerView view,
    DockerContainer container,
  ) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final stats = view.stats[container.name];
    final health = healthLabel(l10n, container.health);
    final webUi = container.webUiFor(server.url);
    final operator = server.role == Role.operator;
    final busy = _running != null;

    Widget actionButton(ContainerAction action, IconData icon, String label) =>
        FilledButton.tonalIcon(
          onPressed: busy ? null : () => _act(action),
          icon: _running == action
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon),
          label: Text(label),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        if (!view.connected) const ReconnectingBanner(),
        Card(
          child: ListTile(
            leading: ContainerIcon(container: container, size: 44),
            title: Text(
              '${stateLabel(l10n, container.state)}${health == null ? '' : ' · $health'}',
              style: TextStyle(color: stateColor(colors, container)),
            ),
            subtitle: Text(container.image),
          ),
        ),
        if (container.isRunning)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Row(
                    l10n.cpu,
                    stats?.cpuPercent == null ? '…' : formatPercent(stats!.cpuPercent!),
                  ),
                  _Row(l10n.memory, stats == null ? '…' : formatMemory(stats.memoryBytes)),
                  _Row(
                    l10n.network,
                    stats?.rxBytesPerSecond == null
                        ? '…'
                        : '↓ ${formatBitRate(stats!.rxBytesPerSecond!)}   '
                              '↑ ${formatBitRate(stats.txBytesPerSecond ?? 0)}',
                  ),
                  _Row(
                    l10n.disk,
                    stats?.readBytesPerSecond == null
                        ? '…'
                        : l10n.diskRates(
                            formatByteRate(stats!.readBytesPerSecond!),
                            formatByteRate(stats.writeBytesPerSecond ?? 0),
                          ),
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.cpuDockerHint, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        if (operator)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!container.isRunning)
                  actionButton(ContainerAction.start, Icons.play_arrow, l10n.start)
                else ...[
                  actionButton(ContainerAction.restart, Icons.restart_alt, l10n.restart),
                  actionButton(ContainerAction.stop, Icons.stop, l10n.stop),
                ],
                OutlinedButton.icon(
                  onPressed: () => context.push(
                    '/servers/$_id/containers/${Uri.encodeComponent(container.name)}/logs',
                  ),
                  icon: const Icon(Icons.article_outlined),
                  label: Text(l10n.logs),
                ),
              ],
            ),
          )
        else
          Padding(padding: const EdgeInsets.all(8), child: Text(l10n.viewerNoActionsLogs)),
        if (webUi != null && container.isRunning)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              onPressed: () => launchUrl(webUi, mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new),
              label: Text(l10n.openWebUi('${webUi.host}:${webUi.port}')),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(l10n.status, container.status),
                if (container.network != null) _Row(l10n.network, container.network!),
                _Row(
                  l10n.ports,
                  container.ports.isEmpty
                      ? l10n.portsNone
                      : container.ports
                            .map(
                              (port) => port.publicPort == null
                                  ? '${port.privatePort}/${port.protocol}'
                                  : '${port.publicPort} → ${port.privatePort}/${port.protocol}',
                            )
                            .join('\n'),
                ),
                if (container.autostart != null)
                  _Row(l10n.startsAutomatically, container.autostart! ? l10n.yes : l10n.no),
                if (container.createdAt != null)
                  _Row(l10n.createdAt, formatDateTime(container.createdAt!)),
                _Row(l10n.id, container.id),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------

class ContainerLogsScreen extends ConsumerStatefulWidget {
  const ContainerLogsScreen({required this.serverId, required this.name, super.key});

  final String serverId;
  final String name;

  @override
  ConsumerState<ContainerLogsScreen> createState() => _ContainerLogsScreenState();
}

class _ContainerLogsScreenState extends ConsumerState<ContainerLogsScreen> {
  var _tail = 200;

  @override
  Widget build(BuildContext context) {
    final key = (widget.serverId, widget.name, _tail);
    final l10n = context.l10n;
    final logs = ref.watch(containerLogsProvider(key));
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.logsTitle(widget.name)),
        actions: [
          PopupMenuButton<int>(
            tooltip: l10n.howManyLines,
            initialValue: _tail,
            onSelected: (tail) => setState(() => _tail = tail),
            itemBuilder: (_) => [
              for (final tail in const [200, 500, 1000])
                PopupMenuItem(value: tail, child: Text(l10n.lastLines(tail))),
            ],
            icon: const Icon(Icons.filter_list),
          ),
          IconButton(
            tooltip: l10n.refresh,
            onPressed: () => ref.invalidate(containerLogsProvider(key)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: switch (logs) {
        AsyncError(:final error) => LoadFailure(
          message: describeDockerError(l10n, error),
          onRetry: () => ref.invalidate(containerLogsProvider(key)),
        ),
        AsyncValue(value: final value?) when value.lines.isEmpty => Center(
          child: Text(l10n.noLogLines),
        ),
        AsyncValue(value: final value?) => ListView.builder(
          // Newest at the bottom, where the list starts.
          reverse: true,
          padding: const EdgeInsets.all(8),
          itemCount: value.lines.length + (value.truncated ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == value.lines.length) {
              return Padding(
                padding: const EdgeInsets.all(8),
                child: Text(l10n.olderLinesOmitted, textAlign: TextAlign.center),
              );
            }
            final line = value.lines[value.lines.length - 1 - index];
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (line.at != null)
                      TextSpan(
                        text: '${formatTime(line.at!)} ',
                        style: TextStyle(color: colors.outline),
                      ),
                    TextSpan(
                      text: line.text,
                      style: line.isError ? TextStyle(color: colors.error) : null,
                    ),
                  ],
                ),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            );
          },
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}
