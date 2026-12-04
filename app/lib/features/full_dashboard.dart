import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/containers.dart';
import '../core/dashboard.dart';
import '../core/docker.dart';
import '../core/monitoring.dart';
import '../core/overview.dart';
import '../core/preferences.dart';
import '../core/servers.dart';
import '../core/vms.dart';
import '../l10n/l10n.dart';
import 'board_grid.dart';
import 'card_bodies.dart';
import 'disk_widgets.dart';
import 'docker_screens.dart';
import 'format.dart';
import 'full_screen.dart';
import 'server_screen.dart';
import 'ui.dart';
import 'vm_screens.dart';

/// The server at a glance, filling the screen and keeping it on: system, array,
/// containers, VMs and disks over one live channel.
class FullDashboardScreen extends ConsumerStatefulWidget {
  const FullDashboardScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<FullDashboardScreen> createState() => _FullDashboardScreenState();
}

class _FullDashboardScreenState extends ConsumerState<FullDashboardScreen> {
  var _editing = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = widget.serverId;
    final server = ref.watch(serverProvider(id));
    final overview = ref.watch(overviewProvider(id));
    final dashboard = overview.value?.dashboard;
    final details = [
      if (dashboard?.array?.version case final version?) 'Unraid $version',
      if (dashboard?.system case final system?) l10n.uptime(formatDuration(system.uptime)),
    ].join(' · ');
    void toggleEditing() {
      Design.of(context).tick();
      setState(() => _editing = !_editing);
      // The pages hold still while the cards are moved.
      context.getInheritedWidgetOfExactType<FullScreenScope>()?.onLock(_editing);
    }

    return FullScreenFrame(
      header: (context, now, close) => FullScreenHeader(
        title: server?.name ?? '',
        details: _editing ? l10n.customizeHint : details,
        connected: overview.value?.connected ?? true,
        now: now,
        onClose: close,
        showClock: !_editing,
        actions: [
          if (_editing) ...[
            IconButton(
              tooltip: l10n.resetLayout,
              onPressed: () {
                Design.of(context).tick();
                ref.read(preferencesProvider.notifier).resetFullBoard();
              },
              icon: const Icon(Icons.restart_alt),
            ),
            const SizedBox(width: 6),
            FilledButton(onPressed: toggleEditing, child: Text(l10n.done)),
          ] else ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: l10n.customize,
              onPressed: server == null ? null : toggleEditing,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.dashboard_customize_outlined),
            ),
          ],
        ],
      ),
      body: server == null
          ? Center(child: Text(l10n.serverRemoved))
          : liveBody(
              overview,
              onRetry: () => ref.invalidate(overviewProvider(id)),
              builder: (overview) => _Board(
                overview,
                ref.watch(systemHistoryProvider(id)),
                ref.watch(preferencesProvider).value ?? const Preferences(),
                editing: _editing,
              ),
            ),
    );
  }
}

/// The cards on the shared grid. Lying down, the rows share the screen's
/// height and nothing scrolls while every row can still be read; otherwise
/// they scroll.
class _Board extends StatelessWidget {
  const _Board(this.overview, this.history, this.prefs, {required this.editing});

  final Overview overview;
  final SystemHistory history;
  final Preferences prefs;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final dashboard = overview.dashboard;
    final system = dashboard.system;
    final panels = <String, (double, Widget)>{
      'full:cpu': (150, _CpuPanel(system, history)),
      'full:memory': (150, _MemoryPanel(system, history)),
      'full:network': (150, _NetworkPanel(system, history)),
      'full:array': (150, _ArrayStatusPanel(dashboard)),
      'full:docker': (180, _ContainersPanel(overview.docker)),
      'full:vms': (180, _VmsPanel(overview.vms)),
      'full:disks': (180, _DisksPanel(dashboard)),
    };
    return BoardGrid(
      fill: true,
      prefs: prefs,
      editing: editing,
      order: defaultFullOrder,
      cards: [
        for (final id in prefs.arrange(panels.keys))
          BoardCard(id: id, minWidth: panels[id]!.$1, child: panels[id]!.$2),
      ],
    );
  }
}

TextStyle _figure(BuildContext context) => Design.of(context).figure(Palette.of(context), 22);
TextStyle _caption(BuildContext context) =>
    TextStyle(fontSize: 12, color: Palette.of(context).muted, fontFeatures: tabular);
const _panelPadding = EdgeInsets.all(12);

/// A figure panel: its heading, and a body that fills the rest.
Widget _figurePanel({
  required String title,
  required IconData icon,
  required Widget body,
  Widget? trailing,
}) => Panel(
  title: title,
  icon: icon,
  trailing: trailing,
  padding: _panelPadding,
  expand: true,
  child: body,
);

/// Shrinks [child] to fit when the panel is short, instead of cutting it off.
class _ScaleDown extends StatelessWidget {
  const _ScaleDown({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: SizedBox(width: box.maxWidth, child: child),
    ),
  );
}

class _CpuPanel extends StatelessWidget {
  const _CpuPanel(this.system, this.history);

  final SystemSnapshot? system;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final system = this.system;
    final cpu = system?.cpuPercent;
    return _figurePanel(
      title: l10n.cpu,
      icon: Icons.memory,
      body: FigureBody(
        fraction: cpu == null ? null : cpu / 100,
        value: cpu == null ? '…' : formatPercent(cpu),
        color: p.accent,
        caption: system == null
            ? null
            : '${l10n.threads(system.cores)}\n'
                  '${l10n.load(system.load.map((value) => formatDecimal(value, 2)).join(' / '))}',
        chart: Sparkline(
          lines: [(history.cpu, p.accent)],
          capacity: SystemHistory.length,
          max: 100,
        ),
      ),
    );
  }
}

class _MemoryPanel extends StatelessWidget {
  const _MemoryPanel(this.system, this.history);

  final SystemSnapshot? system;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final system = this.system;
    final fraction = system == null || system.memoryTotalBytes <= 0
        ? null
        : system.memoryUsedBytes / system.memoryTotalBytes;
    return _figurePanel(
      title: l10n.memory,
      icon: Icons.developer_board,
      body: FigureBody(
        fraction: fraction,
        value: fraction == null ? '…' : formatPercent(fraction * 100),
        color: p.accent3,
        caption: system == null
            ? null
            : l10n.usedOf(
                formatMemory(system.memoryUsedBytes),
                formatMemory(system.memoryTotalBytes),
              ),
        chart: Sparkline(
          lines: [(history.memory, p.accent3)],
          capacity: SystemHistory.length,
          max: 1,
        ),
      ),
    );
  }
}

class _NetworkPanel extends StatelessWidget {
  const _NetworkPanel(this.system, this.history);

  final SystemSnapshot? system;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final system = this.system;
    final links = system?.network ?? const [];
    return _figurePanel(
      title: context.l10n.network,
      icon: Icons.swap_vert,
      trailing: links.length == 1 ? Pill(links.single.name, color: p.muted) : null,
      body: system == null
          ? const Center(child: CircularProgressIndicator())
          : NetworkBody(system: system, history: history),
    );
  }
}

class _ArrayStatusPanel extends StatelessWidget {
  const _ArrayStatusPanel(this.dashboard);

  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final array = dashboard.array;
    if (array == null) {
      return _figurePanel(
        title: l10n.sectionArray,
        icon: Icons.storage,
        body: Center(
          child: dashboard.has('array')
              ? const CircularProgressIndicator()
              : Text(l10n.unavailableHere, style: _caption(context)),
        ),
      );
    }
    final progress = array.progressPercent;
    final operation = arrayOperation(l10n, array.parityAction);
    final paused = array.parityStatus == ParityStatus.paused;
    final last = lastCheckText(l10n, array);
    return _figurePanel(
      title: l10n.sectionArray,
      icon: Icons.storage,
      body: _ScaleDown(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                StatusDot(array.isStarted ? p.green : p.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    arrayState(l10n, array.mdState),
                    style: _figure(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (array.parityStatus != ParityStatus.idle) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      paused ? l10n.operationPaused(operation) : operation,
                      style: _caption(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (progress != null)
                    Text(
                      formatPercent(progress),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: tabular),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Bar(
                fraction: progress == null ? null : progress / 100,
                color: paused ? p.amber : p.accent,
                height: 8,
              ),
              if (array.parityStatus == ParityStatus.running) ...[
                const SizedBox(height: 4),
                Text(parityPace(l10n, array), style: _caption(context), maxLines: 1),
              ],
            ] else if (last != null)
              Text(last, style: _caption(context), maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

/// One line of a list panel: a state dot, a name and a figure.
class _ListRow extends StatelessWidget {
  const _ListRow({required this.color, required this.name, required this.value, this.extra});

  final Color color;
  final String name;
  final Widget value;
  final Widget? extra;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        StatusDot(color, size: 8),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
        ),
        if (extra != null) ...[const SizedBox(width: 8), extra!],
        const SizedBox(width: 8),
        value,
      ],
    ),
  );
}

/// A list panel's body, or why it has none.
Widget _listBody<T>({
  required bool available,
  required List<T>? items,
  required String empty,
  required Widget Function(T item) row,
}) => Builder(
  builder: (context) {
    if (!available) {
      return Center(child: Text(context.l10n.unavailableHere, style: _caption(context)));
    }
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) return Center(child: Text(empty, style: _caption(context)));
    return ListView(padding: EdgeInsets.zero, children: [for (final item in items) row(item)]);
  },
);

Widget _muted(String text) => Builder(builder: (context) => Text(text, style: _caption(context)));

class _ContainersPanel extends StatelessWidget {
  const _ContainersPanel(this.view);

  final DockerView view;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final containers = view.containers;
    // Running first, the busiest on top.
    final sorted = containers == null
        ? null
        : ([...containers]..sort((a, b) {
            if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
            final byCpu = (view.stats[b.name]?.cpuPercent ?? -1).compareTo(
              view.stats[a.name]?.cpuPercent ?? -1,
            );
            return byCpu != 0 ? byCpu : a.name.compareTo(b.name);
          }));
    final running = containers?.where((container) => container.isRunning).length;
    return Panel(
      title: l10n.tabDocker,
      icon: Icons.widgets_outlined,
      padding: _panelPadding,
      expand: true,
      trailing: containers == null ? null : Pill('$running/${containers.length}', color: p.green),
      child: _listBody<DockerContainer>(
        available: view.available,
        items: sorted,
        empty: l10n.noContainers,
        row: (container) {
          final cpu = view.stats[container.name]?.cpuPercent;
          return _ListRow(
            color: stateColor(Palette.of(context), container),
            name: container.name,
            value: _muted(
              container.isRunning
                  ? (cpu == null ? '…' : formatPercent(cpu))
                  : stateLabel(l10n, container.state),
            ),
          );
        },
      ),
    );
  }
}

class _VmsPanel extends StatelessWidget {
  const _VmsPanel(this.view);

  final VmView view;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final vms = view.vms;
    final sorted = vms == null
        ? null
        : ([...vms]..sort((a, b) {
            if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }));
    final running = vms?.where((vm) => vm.isRunning).length;
    return Panel(
      title: l10n.tabVms,
      icon: Icons.computer_outlined,
      padding: _panelPadding,
      expand: true,
      trailing: vms == null ? null : Pill('$running/${vms.length}', color: p.green),
      child: _listBody<Vm>(
        available: view.available,
        items: sorted,
        empty: l10n.noVms,
        row: (vm) {
          final cpu = view.stats[vm.uuid]?.cpuPercent;
          return _ListRow(
            color: vmStateColor(Palette.of(context), vm.state),
            name: vm.name,
            value: _muted(
              vm.isRunning && cpu != null ? formatPercent(cpu) : vmStateLabel(l10n, vm.state),
            ),
          );
        },
      ),
    );
  }
}

class _DisksPanel extends StatelessWidget {
  const _DisksPanel(this.dashboard);

  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final disks = dashboard.disks == null
        ? null
        : [for (final (_, group) in groupDisks(l10n, dashboard.disks!)) ...group];
    final temperatures = [
      for (final disk in disks ?? const <Disk>[])
        if (!disk.spunDown) ?disk.temperatureCelsius,
    ];
    final hottest = temperatures.isEmpty ? null : temperatures.reduce((a, b) => a > b ? a : b);
    return Panel(
      title: l10n.sectionDisks,
      icon: Icons.album_outlined,
      padding: _panelPadding,
      expand: true,
      trailing: hottest == null
          ? null
          : Pill(l10n.hottest('$hottest °C'), color: temperatureColor(colors, hottest) ?? p.green),
      child: _listBody<Disk>(
        available: dashboard.has('disks'),
        items: disks,
        empty: l10n.unavailableHere,
        row: (disk) {
          final problem = !disk.isHealthy || (disk.errors ?? 0) > 0;
          final filesystem = disk.filesystem;
          return _ListRow(
            color: problem
                ? p.red
                : disk.spunDown
                ? p.muted
                : p.green,
            name: disk.slot,
            extra: filesystem == null
                ? null
                : SizedBox(width: 54, child: Bar(fraction: filesystem.usedFraction, height: 5)),
            value: SizedBox(
              width: 48,
              child: Align(
                alignment: Alignment.centerRight,
                child: disk.spunDown || disk.temperatureCelsius == null
                    ? Icon(Icons.bedtime_outlined, size: 16, color: p.muted)
                    : Text(
                        '${disk.temperatureCelsius} °C',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontFeatures: tabular,
                          color: temperatureColor(colors, disk.temperatureCelsius) ?? p.text,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
