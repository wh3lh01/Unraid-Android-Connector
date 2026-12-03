import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/agent_client.dart';
import '../core/dashboard.dart';
import '../core/monitoring.dart';
import '../core/pinned_http.dart';
import '../l10n/l10n.dart';
import 'disk_widgets.dart';
import 'error_text.dart';
import 'format.dart';
import 'ui.dart';
import 'server_screen.dart' show CertificateChanged;

/// One disk: what emhttp knows, live, and SMART only when asked.
class DiskScreen extends ConsumerStatefulWidget {
  const DiskScreen({required this.serverId, required this.slot, super.key});

  final String serverId;
  final String slot;

  @override
  ConsumerState<DiskScreen> createState() => _DiskScreenState();
}

class _DiskScreenState extends ConsumerState<DiskScreen> {
  /// SMART runs a program on the server, so it waits for a tap.
  bool _smartRequested = false;

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(dashboardProvider(widget.serverId));
    final disk = dashboard.value?.disks?.where((disk) => disk.slot == widget.slot).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(widget.slot)),
      body: switch (dashboard) {
        AsyncError(error: PinMismatchException()) => const CertificateChanged(),
        AsyncError(:final error) => Center(child: Text(describeError(context.l10n, error))),
        _ when disk == null => const Center(child: CircularProgressIndicator()),
        _ => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            StyledCard(child: DiskTile(disk: disk)),
            StyledCard(child: _Details(disk)),
            const SizedBox(height: 8),
            if (!_smartRequested)
              StyledCard(
                child: ListTile(
                  leading: const Icon(Icons.health_and_safety_outlined),
                  title: Text(context.l10n.readSmart),
                  subtitle: Text(
                    disk.spunDown ? context.l10n.smartAsleepHint : context.l10n.smartAskHint,
                  ),
                  onTap: () => setState(() => _smartRequested = true),
                ),
              )
            else
              _Smart(serverId: widget.serverId, slot: widget.slot),
          ],
        ),
      },
    );
  }
}

class _Details extends StatelessWidget {
  const _Details(this.disk);

  final Disk disk;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filesystem = disk.filesystem;
    final rows = <(String, String)>[
      (l10n.diskId, disk.id),
      if (disk.transport != null) (l10n.diskConnection, disk.transport!.toUpperCase()),
      (l10n.diskState, disk.status ?? '—'),
      if (disk.errors != null) (l10n.diskErrors, '${disk.errors}'),
      if (filesystem != null) ...[
        (l10n.filesystem, filesystem.type),
        (
          l10n.used,
          l10n.usedOf(formatBytes(filesystem.usedBytes), formatBytes(filesystem.sizeBytes)),
        ),
        (l10n.free, formatBytes(filesystem.freeBytes)),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          for (final (label, value) in rows)
            ListTile(dense: true, title: Text(label), trailing: Text(value)),
        ],
      ),
    );
  }
}

class _Smart extends ConsumerWidget {
  const _Smart({required this.serverId, required this.slot});

  final String serverId;
  final String slot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (serverId, slot);
    return switch (ref.watch(smartProvider(key))) {
      AsyncData(:final value) => _SmartReportView(
        value,
        onRefresh: () => ref.invalidate(smartProvider(key)),
      ),
      AsyncError(:final error) => StyledCard(
        child: ListTile(
          leading: const Icon(Icons.error_outline),
          title: Text(
            error is AgentException && error.statusCode == 503
                ? context.l10n.smartUnreadable
                : describeError(context.l10n, error),
          ),
          trailing: IconButton(
            tooltip: context.l10n.retry,
            onPressed: () => ref.invalidate(smartProvider(key)),
            icon: const Icon(Icons.refresh),
          ),
        ),
      ),
      _ => const StyledCard(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
    };
  }
}

class _SmartReportView extends StatelessWidget {
  const _SmartReportView(this.report, {required this.onRefresh});

  final SmartReport report;
  final VoidCallback onRefresh;

  static String _notRead(AppLocalizations l10n, SmartState state) => switch (state) {
    SmartState.skipped => l10n.smartSkipped,
    SmartState.standby => l10n.smartStandby,
    SmartState.unsupported => l10n.smartUnsupported,
    SmartState.unavailable => l10n.smartUnreadable,
    SmartState.ok => '',
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final refresh = IconButton(
      tooltip: l10n.readAgain,
      onPressed: onRefresh,
      icon: const Icon(Icons.refresh),
    );
    if (report.state != SmartState.ok) {
      return StyledCard(
        child: ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(_notRead(l10n, report.state)),
          trailing: refresh,
        ),
      );
    }
    final failing = report.isFailing;
    final attributes = [
      for (final attribute in report.attributes)
        if (attribute.failed != null || const {5, 187, 197, 198, 199}.contains(attribute.id))
          attribute,
    ];
    return StyledCard(
      color: failing ? colors.errorContainer : null,
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              failing ? Icons.warning_amber : Icons.verified_outlined,
              color: failing ? colors.error : colors.primary,
            ),
            title: Text(
              failing ? l10n.smartFailing : l10n.smartPassed,
              style: TextStyle(color: failing ? colors.onErrorContainer : null),
            ),
            subtitle: Text(l10n.readAt(formatDateTime(report.checkedAt))),
            trailing: refresh,
          ),
          if (failing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(l10n.smartFailingAdvice),
            ),
          if (report.temperatureCelsius != null)
            ListTile(
              dense: true,
              title: Text(l10n.temperature),
              trailing: Text('${report.temperatureCelsius!.round()} °C'),
            ),
          if (report.powerOnHours != null)
            ListTile(
              dense: true,
              title: Text(l10n.powerOnHours),
              trailing: Text('${report.powerOnHours}'),
            ),
          if (report.nvmePercentageUsed != null)
            ListTile(
              dense: true,
              title: Text(l10n.wear),
              trailing: Text('${report.nvmePercentageUsed} %'),
            ),
          if (report.nvmeMediaErrors != null)
            ListTile(
              dense: true,
              title: Text(l10n.mediaErrors),
              trailing: Text('${report.nvmeMediaErrors}'),
            ),
          for (final attribute in attributes)
            ListTile(
              dense: true,
              title: Text(attribute.name.replaceAll('_', ' ')),
              subtitle: attribute.failed == null
                  ? null
                  : Text(
                      attribute.failed == 'now'
                          ? l10n.belowThresholdNow
                          : l10n.belowThresholdBefore,
                      style: TextStyle(color: colors.error),
                    ),
              trailing: Text(attribute.raw),
            ),
        ],
      ),
    );
  }
}
