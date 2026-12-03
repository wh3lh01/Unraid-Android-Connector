import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/containers.dart';
import '../core/dashboard.dart';
import '../core/monitoring.dart';
import '../core/pinned_http.dart';
import '../core/servers.dart';
import '../core/vms.dart';
import '../l10n/l10n.dart';
import 'disk_widgets.dart';
import 'docker_screens.dart';
import 'vm_screens.dart';
import 'error_text.dart';
import 'format.dart';

/// The server's tabs. Only the open tab is built, so only its live channel runs.
class ServerScreen extends ConsumerStatefulWidget {
  const ServerScreen({required this.id, this.initialTab = 0, super.key});

  final String id;
  final int initialTab;

  @override
  ConsumerState<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends ConsumerState<ServerScreen> {
  late int _tab = widget.initialTab;

  String get id => widget.id;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final server = ref.watch(serverProvider(id));
    if (server == null) return Scaffold(body: Center(child: Text(l10n.serverRemoved)));

    return Scaffold(
      appBar: AppBar(
        title: Text(server.name),
        actions: [
          IconButton(
            tooltip: l10n.reconnect,
            onPressed: () => switch (_tab) {
              0 => ref.invalidate(dashboardProvider(id)),
              1 => ref.invalidate(dockerProvider(id)),
              _ => ref.invalidate(vmsProvider(id)),
            },
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: l10n.removeFromPhone,
            onPressed: () => _remove(context, ref),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: switch (_tab) {
        0 => _DashboardTab(serverId: id),
        1 => DockerTab(serverId: id),
        _ => VmsTab(serverId: id),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (tab) => setState(() => _tab = tab),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.dashboard_outlined),
            label: l10n.tabDashboard,
          ),
          NavigationDestination(icon: const Icon(Icons.widgets_outlined), label: l10n.tabDocker),
          NavigationDestination(icon: const Icon(Icons.computer_outlined), label: l10n.tabVms),
        ],
      ),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.removeQuestion),
        content: Text(context.l10n.removeBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.remove),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(serversProvider.notifier).remove(id);
    if (context.mounted) context.go('/');
  }
}

class _DashboardTab extends ConsumerWidget {
  const _DashboardTab({required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => liveBody(
    ref.watch(dashboardProvider(serverId)),
    onRetry: () => ref.invalidate(dashboardProvider(serverId)),
    builder: (dashboard) => _DashboardView(serverId: serverId, dashboard: dashboard),
  );
}

/// Loading, a final error, or the data, which stays while a refresh runs.
Widget liveBody<T>(
  AsyncValue<T> value, {
  required VoidCallback onRetry,
  required Widget Function(T data) builder,
}) => switch (value) {
  AsyncError(error: PinMismatchException()) => const CertificateChanged(),
  AsyncError(:final error) => Builder(
    builder: (context) =>
        LoadFailure(message: describeError(context.l10n, error), onRetry: onRetry),
  ),
  AsyncValue(:final value?) => builder(value),
  _ => const Center(child: CircularProgressIndicator()),
};

class LoadFailure extends StatelessWidget {
  const LoadFailure({required this.message, required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onRetry, child: Text(context.l10n.retry)),
        ],
      ),
    ),
  );
}

class ReconnectingBanner extends StatelessWidget {
  const ReconnectingBanner({super.key});

  @override
  Widget build(BuildContext context) => MaterialBanner(
    content: Text(context.l10n.reconnecting),
    leading: const Icon(Icons.cloud_off),
    actions: const [SizedBox.shrink()],
  );
}

class _DashboardView extends StatelessWidget {
  const _DashboardView({required this.serverId, required this.dashboard});

  final String serverId;
  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final disks = dashboard.disks;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (!dashboard.connected) const ReconnectingBanner(),
        _Section(
          title: l10n.sectionSystem,
          unavailable: !dashboard.has('system'),
          child: dashboard.system == null ? null : _SystemCard(dashboard.system!),
        ),
        _Section(
          title: l10n.sectionArray,
          unavailable: !dashboard.has('array'),
          child: dashboard.array == null ? null : _ArrayCard(dashboard.array!),
        ),
        if (!dashboard.has('disks'))
          _Section(title: l10n.sectionDisks, unavailable: true)
        else if (disks == null)
          _Section(title: l10n.sectionDisks)
        else
          for (final (title, group) in groupDisks(l10n, disks))
            _Section(
              title: title,
              child: Card(
                child: Column(
                  children: [
                    for (final disk in group)
                      DiskTile(
                        disk: disk,
                        onTap: () => context.push(
                          '/servers/$serverId/disks/${Uri.encodeComponent(disk.slot)}',
                        ),
                      ),
                  ],
                ),
              ),
            ),
        if (dashboard.capabilities.agentVersion.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              [
                l10n.agentVersion(dashboard.capabilities.agentVersion),
                if (dashboard.array?.version case final version?) 'Unraid $version',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// A titled block; without content it shows a spinner or why it is missing.
class _Section extends StatelessWidget {
  const _Section({required this.title, this.child, this.unavailable = false});

  final String title;
  final Widget? child;
  final bool unavailable;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (unavailable)
          Card(child: ListTile(title: Text(context.l10n.unavailableHere)))
        else
          child ??
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
      ],
    ),
  );
}

class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value, required this.fraction});

  final String label;
  final String value;
  final double? fraction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: fraction?.clamp(0, 1)),
      ],
    ),
  );
}

class _SystemCard extends StatelessWidget {
  const _SystemCard(this.system);

  final SystemSnapshot system;

  @override
  Widget build(BuildContext context) {
    final cpu = system.cpuPercent;
    final memoryFraction = system.memoryTotalBytes > 0
        ? system.memoryUsedBytes / system.memoryTotalBytes
        : null;
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Meter(
              label: l10n.cpuThreads(system.cores),
              value: cpu == null ? '…' : formatPercent(cpu),
              fraction: cpu == null ? null : cpu / 100,
            ),
            _Meter(
              label: l10n.memory,
              value: l10n.usedOf(
                formatMemory(system.memoryUsedBytes),
                formatMemory(system.memoryTotalBytes),
              ),
              fraction: memoryFraction,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.uptimeLoad(
                formatDuration(system.uptime),
                system.load.map((value) => formatDecimal(value, 2)).join(' / '),
              ),
              style: small,
            ),
            for (final link in system.network)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(Icons.lan_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(link.name)),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: Text(
                        '↓ ${_rate(link.rxBytesPerSecond)}   ↑ ${_rate(link.txBytesPerSecond)}',
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _rate(int? bytesPerSecond) =>
      bytesPerSecond == null ? '…' : formatBitRate(bytesPerSecond);
}

class _ArrayCard extends StatelessWidget {
  const _ArrayCard(this.array);

  final ArrayStatus array;

  static String _state(AppLocalizations l10n, String mdState) => switch (mdState) {
    'STARTED' => l10n.arrayStarted,
    'STOPPED' => l10n.arrayStopped,
    _ => mdState,
  };

  static String _operation(AppLocalizations l10n, String? action) =>
      switch (action?.split(' ').first) {
        'check' => l10n.operationCheck,
        'recon' => l10n.operationRebuild,
        'clear' => l10n.operationClear,
        _ => action ?? l10n.operationParity,
      };

  static String _lastResult(AppLocalizations l10n, int? exitCode, int? errors) =>
      switch (exitCode) {
        null => '',
        0 => errors == null || errors == 0 ? l10n.resultNoErrors : l10n.errorCount(errors),
        -4 => l10n.resultCancelled,
        _ => l10n.resultExitCode(exitCode),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final progress = array.progressPercent;
    final operation = _operation(l10n, array.parityAction);
    final lastResult = _lastResult(l10n, array.lastCheckExitCode, array.lastCheckErrors);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  array.isStarted ? Icons.check_circle : Icons.stop_circle_outlined,
                  color: array.isStarted ? colors.primary : colors.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _state(l10n, array.mdState),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (array.parityStatus != ParityStatus.idle) ...[
              _Meter(
                label: array.parityStatus == ParityStatus.paused
                    ? l10n.operationPaused(operation)
                    : operation,
                value: progress == null ? '' : formatPercent(progress),
                fraction: progress == null ? null : progress / 100,
              ),
              if (array.parityStatus == ParityStatus.running)
                Text(
                  [
                    if (array.speedBytesPerSecond != null)
                      formatByteRate(array.speedBytesPerSecond!),
                    if (array.remaining != null) l10n.timeLeft(formatDuration(array.remaining!)),
                  ].join(' · '),
                  style: small,
                ),
            ] else if (array.lastCheckFinished != null || array.lastCheckStarted != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  lastResult.isEmpty
                      ? l10n.lastCheck(
                          formatDateTime((array.lastCheckFinished ?? array.lastCheckStarted)!),
                        )
                      : l10n.lastCheckResult(
                          formatDateTime((array.lastCheckFinished ?? array.lastCheckStarted)!),
                          lastResult,
                        ),
                  style: small,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Nothing is sent to the server and there is no way to go on from here.
class CertificateChanged extends StatelessWidget {
  const CertificateChanged({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.errorContainer,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.l10n.certificateChanged,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onErrorContainer),
          ),
        ),
      ),
    );
  }
}
