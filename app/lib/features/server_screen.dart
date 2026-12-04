import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/containers.dart';
import '../core/dashboard.dart';
import '../core/demo.dart';
import '../core/monitoring.dart';
import '../core/pinned_http.dart';
import '../core/preferences.dart';
import '../core/server_info.dart';
import '../core/servers.dart';
import '../core/vms.dart';
import '../l10n/l10n.dart';
import 'board_grid.dart';
import 'card_bodies.dart';
import 'disk_widgets.dart';
import 'docker_screens.dart';
import 'notifications_screen.dart';
import 'resources_tab.dart';
import 'vm_screens.dart';
import 'error_text.dart';
import 'format.dart';
import 'full_screen.dart';
import 'ui.dart';

/// The server's tabs. Only the open tab is built, so only its live channel runs.
/// Turning the phone sideways opens the open tab's full screen.
class ServerScreen extends ConsumerStatefulWidget {
  const ServerScreen({required this.id, this.initialTab = 0, super.key});

  final String id;
  final int initialTab;

  @override
  ConsumerState<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends ConsumerState<ServerScreen> {
  late int _tab = widget.initialTab;
  Orientation? _orientation;

  String get id => widget.id;

  /// Only a turn from upright to sideways opens it, so closing it while the
  /// phone is still sideways does not open it again.
  void _followRotation(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final turnedSideways =
        _orientation == Orientation.portrait && orientation == Orientation.landscape;
    _orientation = orientation;
    if (!turnedSideways || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openFull(rotated: true));
    });
  }

  /// Opens the open tab's full screen; the tab follows the page it was left on.
  Future<void> _openFull({bool rotated = false}) async {
    final page = await context.push<int>(
      '/servers/$id/full?view=${fullViewForTab(_tab).name}${rotated ? '&rotated=1' : ''}',
    );
    if (mounted && page != null && page != _tab) setState(() => _tab = page);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final server = ref.watch(serverProvider(id));
    if (server == null) return Scaffold(body: Center(child: Text(l10n.serverRemoved)));
    _followRotation(context);

    final editing = _tab == 0 && ref.watch(dashboardEditingProvider);
    return Scaffold(
      appBar: AppBar(
        title: isDemo(id)
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(server.name, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Pill(l10n.demoBadge, color: Palette.of(context).amber),
                ],
              )
            : Text(server.name),
        actions: [
          NotificationBell(serverId: id),
          IconButton(
            // Each tab has its own, lying down.
            tooltip: _tab == 0 ? l10n.fullDashboard : l10n.fullScreen,
            onPressed: _openFull,
            icon: const Icon(Icons.fullscreen),
          ),
          if (_tab == 0)
            IconButton(
              tooltip: editing ? l10n.done : l10n.customize,
              isSelected: editing,
              onPressed: () {
                Design.of(context).tick();
                ref.read(dashboardEditingProvider.notifier).toggle();
              },
              icon: const Icon(Icons.dashboard_customize_outlined),
              selectedIcon: const Icon(Icons.check),
            ),
          PopupMenuButton<void Function()>(
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: () {
                  ref.invalidate(notificationsProvider(id));
                  switch (_tab) {
                    case 0:
                      ref.invalidate(dashboardProvider(id));
                    case 1:
                      ref.invalidate(dashboardProvider(id));
                      ref.invalidate(hardwareProvider(id));
                    case 2:
                      ref.invalidate(dockerProvider(id));
                    default:
                      ref.invalidate(vmsProvider(id));
                  }
                },
                child: ListTile(leading: const Icon(Icons.refresh), title: Text(l10n.reconnect)),
              ),
              PopupMenuItem(
                value: () => context.push('/appearance'),
                child: ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: Text(l10n.appearance),
                ),
              ),
              if (isDemo(id))
                PopupMenuItem(
                  value: () => context.go('/'),
                  child: ListTile(leading: const Icon(Icons.logout), title: Text(l10n.leaveDemo)),
                )
              else
                PopupMenuItem(
                  value: () => _remove(context, ref),
                  child: ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: Text(l10n.removeFromPhone),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: switch (_tab) {
        0 => _DashboardTab(serverId: id),
        1 => ResourcesTab(serverId: id),
        2 => DockerTab(serverId: id),
        _ => VmsTab(serverId: id),
      },
      bottomNavigationBar: AppNavBar(
        selected: _tab,
        onSelected: (tab) => setState(() => _tab = tab),
        items: [
          (icon: Icons.dashboard_outlined, selectedIcon: Icons.dashboard, label: l10n.tabDashboard),
          (icon: Icons.speed_outlined, selectedIcon: Icons.speed, label: l10n.tabResources),
          (icon: Icons.widgets_outlined, selectedIcon: Icons.widgets, label: l10n.tabDocker),
          (icon: Icons.computer_outlined, selectedIcon: Icons.computer, label: l10n.tabVms),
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
    builder: (dashboard) => _DashboardView(
      serverId: serverId,
      dashboard: dashboard,
      history: ref.watch(systemHistoryProvider(serverId)),
    ),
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
          Icon(Icons.cloud_off_outlined, size: 40, color: Palette.of(context).muted),
          const SizedBox(height: 12),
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
    leading: Icon(Icons.cloud_off, color: Palette.of(context).amber),
    actions: const [SizedBox.shrink()],
  );
}

/// Whether the dashboard is being arranged; it ends when the screen closes.
final dashboardEditingProvider = NotifierProvider.autoDispose<DashboardEditing, bool>(
  DashboardEditing.new,
);

class DashboardEditing extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

class _DashboardView extends ConsumerWidget {
  const _DashboardView({required this.serverId, required this.dashboard, required this.history});

  final String serverId;
  final Dashboard dashboard;
  final SystemHistory history;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final l10n = context.l10n;
    final prefs = ref.watch(preferencesProvider).value ?? const Preferences();
    final editing = ref.watch(dashboardEditingProvider);
    final system = dashboard.system;
    final array = dashboard.array;
    final disks = dashboard.disks;

    Widget waiting(bool available) => Padding(
      padding: const EdgeInsets.all(12),
      child: Center(
        child: available
            ? const CircularProgressIndicator()
            : Text(l10n.unavailableHere, style: TextStyle(color: p.muted)),
      ),
    );

    final cpu = system?.cpuPercent;
    final memory = system == null || system.memoryTotalBytes <= 0
        ? null
        : system.memoryUsedBytes / system.memoryTotalBytes;
    final hasSystem = dashboard.has('system');

    BoardCard card({
      required String id,
      required String title,
      required IconData icon,
      required double minWidth,
      required Widget child,
      Widget? summary,
      bool natural = false,
      bool bleed = false,
    }) {
      final collapsed = prefs.collapsed(id) && !editing;
      return BoardCard(
        id: id,
        minWidth: minWidth,
        natural: natural || collapsed,
        child: Panel(
          title: title,
          icon: icon,
          collapsed: collapsed,
          expand: !natural,
          bleed: bleed,
          trailing: collapsed ? summary : null,
          controls: editing ? const [] : [CollapseButton(id, collapsed: collapsed)],
          child: child,
        ),
      );
    }

    final cards = [
      card(
        id: 'cpu',
        title: l10n.cpu,
        icon: Icons.memory,
        minWidth: 140,
        summary: cpu == null ? null : Pill(formatPercent(cpu), color: p.level(cpu / 100)),
        child: system == null
            ? waiting(hasSystem)
            : FigureBody(
                fraction: cpu == null ? null : cpu / 100,
                value: cpu == null ? '…' : formatPercent(cpu),
                caption:
                    '${l10n.threads(system.cores)}\n'
                    '${l10n.load(system.load.map((value) => formatDecimal(value, 2)).join(' / '))}',
                color: p.accent,
                chart: Sparkline(
                  lines: [(history.cpu, p.accent)],
                  capacity: SystemHistory.length,
                  max: 100,
                ),
              ),
      ),
      card(
        id: 'memory',
        title: l10n.memory,
        icon: Icons.developer_board,
        minWidth: 140,
        summary: memory == null
            ? null
            : Pill(formatPercent(memory * 100), color: p.level(memory, base: p.accent3)),
        child: system == null
            ? waiting(hasSystem)
            : FigureBody(
                fraction: memory,
                value: memory == null ? '…' : formatPercent(memory * 100),
                caption: l10n.usedOf(
                  formatMemory(system.memoryUsedBytes),
                  formatMemory(system.memoryTotalBytes),
                ),
                color: p.accent3,
                chart: Sparkline(
                  lines: [(history.memory, p.accent3)],
                  capacity: SystemHistory.length,
                  max: 1,
                ),
              ),
      ),
      card(
        id: 'network',
        title: l10n.network,
        icon: Icons.swap_vert,
        minWidth: 170,
        summary: system == null ? null : networkSummary(context, system),
        child: system == null ? waiting(hasSystem) : NetworkBody(system: system, history: history),
      ),
      card(
        id: 'array',
        title: l10n.sectionArray,
        icon: Icons.storage,
        minWidth: 220,
        natural: true,
        summary: array == null
            ? null
            : Pill(arrayState(l10n, array.mdState), color: array.isStarted ? p.green : p.muted),
        child: array == null ? waiting(dashboard.has('array')) : _ArrayBody(array),
      ),
      if (!dashboard.has('disks') || disks == null)
        card(
          id: 'disks:Data',
          title: l10n.sectionDisks,
          icon: Icons.album_outlined,
          minWidth: 280,
          natural: true,
          child: waiting(dashboard.has('disks')),
        )
      else
        for (final (title, group) in groupDisks(l10n, disks))
          card(
            id: diskCardId(group),
            title: title,
            icon: Icons.album_outlined,
            minWidth: 280,
            natural: true,
            bleed: true,
            summary: _DiskSummary(group),
            child: Column(
              children: [
                for (final disk in group)
                  DiskTile(
                    disk: disk,
                    onTap: () =>
                        context.push('/servers/$serverId/disks/${Uri.encodeComponent(disk.slot)}'),
                  ),
              ],
            ),
          ),
    ];
    final order = prefs.arrange(cards.map((card) => card.id));
    cards.sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id)));
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 4, 16, d.floatingNav ? 16 : 24),
      children: [
        if (!dashboard.connected)
          const Padding(padding: EdgeInsets.only(bottom: 12), child: ReconnectingBanner()),
        if (editing)
          const _EditBar()
        else if (system != null)
          _Status(connected: dashboard.connected, uptime: system.uptime),
        BoardGrid(cards: cards, prefs: prefs, editing: editing, order: order),
        if (dashboard.capabilities.agentVersion.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Text(
              [
                l10n.agentVersion(dashboard.capabilities.agentVersion),
                if (dashboard.array?.version case final version?) 'Unraid $version',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: p.muted),
            ),
          ),
      ],
    );
  }
}

/// Live or reconnecting, and for how long the server has been up.
class _Status extends StatelessWidget {
  const _Status({required this.connected, required this.uptime});

  final bool connected;
  final Duration uptime;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
      child: Row(
        children: [
          StatusDot(connected ? p.green : p.amber, size: 8),
          const SizedBox(width: 8),
          Text(
            connected ? l10n.live : l10n.offline,
            style: TextStyle(fontWeight: FontWeight.w600, color: p.text),
          ),
          const SizedBox(width: 12),
          Icon(Icons.schedule, size: 15, color: p.muted),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              l10n.uptime(formatDuration(uptime)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.muted, fontSize: 13, fontFeatures: tabular),
            ),
          ),
        ],
      ),
    );
  }
}

/// How to arrange the cards, a way back to the defaults, and done.
class _EditBar extends ConsumerWidget {
  const _EditBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Surface(
        color: p.accent.withValues(alpha: 0.12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.dashboard_customize_outlined, color: p.accent),
                  const SizedBox(width: 12),
                  Expanded(child: Text(l10n.customizeHint)),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Design.of(context).tick();
                      ref.read(preferencesProvider.notifier).resetDashboard();
                    },
                    icon: const Icon(Icons.restart_alt),
                    label: Text(l10n.resetLayout),
                  ),
                  FilledButton(
                    onPressed: () => ref.read(dashboardEditingProvider.notifier).toggle(),
                    child: Text(l10n.done),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The id a group of disks is remembered by, whatever the language.
String diskCardId(List<Disk> group) {
  final type = group.first.type;
  return 'disks:${const {'Parity', 'Data', 'Cache', 'Flash'}.contains(type) ? type : 'Other'}';
}

/// The hottest awake disk of a minimized group, or how many there are.
class _DiskSummary extends StatelessWidget {
  const _DiskSummary(this.group);

  final List<Disk> group;

  @override
  Widget build(BuildContext context) {
    final temperatures = [
      for (final disk in group)
        if (!disk.spunDown) ?disk.temperatureCelsius,
    ];
    if (temperatures.isEmpty) return Pill('${group.length}');
    final hottest = temperatures.reduce((a, b) => a > b ? a : b);
    return Pill(
      context.l10n.hottest('$hottest °C'),
      color: temperatureColor(Theme.of(context).colorScheme, hottest) ?? Palette.of(context).green,
    );
  }
}

/// Minimizes a card to its heading, or opens it again.
class CollapseButton extends ConsumerWidget {
  const CollapseButton(this.id, {required this.collapsed, super.key});

  final String id;
  final bool collapsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PanelControl(
    icon: collapsed ? Icons.expand_more : Icons.expand_less,
    tooltip: collapsed ? context.l10n.expandCard : context.l10n.collapseCard,
    onPressed: () => ref.read(preferencesProvider.notifier).toggleCollapsed(id),
  );
}

TextStyle _caption(BuildContext context) =>
    TextStyle(fontSize: 12, color: Palette.of(context).muted, fontFeatures: tabular);

class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value, required this.fraction, this.color});

  final String label;
  final String value;
  final double? fraction;
  final Color? color;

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
            Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: tabular),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Bar(fraction: fraction, color: color ?? Palette.of(context).accent, height: 8),
      ],
    ),
  );
}

class _ArrayBody extends StatelessWidget {
  const _ArrayBody(this.array);

  final ArrayStatus array;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final progress = array.progressPercent;
    final operation = arrayOperation(l10n, array.parityAction);
    final last = lastCheckText(l10n, array);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            StatusDot(array.isStarted ? p.green : p.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                arrayState(l10n, array.mdState),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        if (array.parityStatus != ParityStatus.idle) ...[
          const SizedBox(height: 6),
          _Meter(
            label: array.parityStatus == ParityStatus.paused
                ? l10n.operationPaused(operation)
                : operation,
            value: progress == null ? '' : formatPercent(progress),
            fraction: progress == null ? null : progress / 100,
            color: array.parityStatus == ParityStatus.paused ? p.amber : p.accent,
          ),
          if (array.parityStatus == ParityStatus.running)
            Text(parityPace(l10n, array), style: _caption(context)),
        ] else if (last != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(last, style: _caption(context)),
          ),
      ],
    );
  }
}

String arrayState(AppLocalizations l10n, String mdState) => switch (mdState) {
  'STARTED' => l10n.arrayStarted,
  'STOPPED' => l10n.arrayStopped,
  _ => mdState,
};

String arrayOperation(AppLocalizations l10n, String? action) => switch (action?.split(' ').first) {
  'check' => l10n.operationCheck,
  'recon' => l10n.operationRebuild,
  'clear' => l10n.operationClear,
  _ => action ?? l10n.operationParity,
};

/// Speed and time left of a running parity operation.
String parityPace(AppLocalizations l10n, ArrayStatus array) => [
  if (array.speedBytesPerSecond != null) formatByteRate(array.speedBytesPerSecond!),
  if (array.remaining != null) l10n.timeLeft(formatDuration(array.remaining!)),
].join(' · ');

/// When the last parity check ran and how it ended, if the server knows.
String? lastCheckText(AppLocalizations l10n, ArrayStatus array) {
  final date = array.lastCheckFinished ?? array.lastCheckStarted;
  if (date == null) return null;
  final result = switch (array.lastCheckExitCode) {
    null => '',
    0 =>
      array.lastCheckErrors == null || array.lastCheckErrors == 0
          ? l10n.resultNoErrors
          : l10n.errorCount(array.lastCheckErrors!),
    -4 => l10n.resultCancelled,
    final code => l10n.resultExitCode(code),
  };
  return result.isEmpty
      ? l10n.lastCheck(formatDateTime(date))
      : l10n.lastCheckResult(formatDateTime(date), result);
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.gpp_bad_outlined, size: 48, color: colors.onErrorContainer),
              const SizedBox(height: 16),
              Text(
                context.l10n.certificateChanged,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
