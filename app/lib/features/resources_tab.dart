import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dashboard.dart';
import '../core/monitoring.dart';
import '../core/server_info.dart';
import '../core/servers.dart';
import '../l10n/l10n.dart';
import 'card_bodies.dart';
import 'disk_widgets.dart';
import 'format.dart';
import 'full_screen.dart';
import 'server_screen.dart';
import 'ui.dart';

/// The machine in detail: what it is, each CPU thread, where the memory
/// goes, the array's room and every temperature. Live, like the dashboard.
class ResourcesTab extends ConsumerWidget {
  const ResourcesTab({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => liveBody(
    ref.watch(dashboardProvider(serverId)),
    onRetry: () {
      ref.invalidate(dashboardProvider(serverId));
      ref.invalidate(hardwareProvider(serverId));
    },
    builder: (dashboard) => _Resources(
      dashboard: dashboard,
      hardware: ref.watch(hardwareProvider(serverId)).value,
      history: ref.watch(systemHistoryProvider(serverId)),
    ),
  );
}

class _Resources extends StatelessWidget {
  const _Resources({required this.dashboard, required this.hardware, required this.history});

  final Dashboard dashboard;
  final Hardware? hardware;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final d = Design.of(context);
    final l10n = context.l10n;
    final p = Palette.of(context);
    final system = dashboard.system;
    final disks = dashboard.disks;
    final oldAgent = !dashboard.has('hardware');
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, d.floatingNav ? 16 : 24),
      children: [
        if (!dashboard.connected)
          const Padding(padding: EdgeInsets.only(bottom: 12), child: ReconnectingBanner()),
        _ServerPanel(dashboard: dashboard, hardware: hardware),
        if (system != null) ...[
          _CpuPanel(system: system, hardware: hardware, history: history),
          _MemoryPanel(system: system),
        ],
        if (disks != null) _ArrayPanel(disks: disks),
        if (system != null) _TemperaturePanel(system: system, disks: disks ?? const []),
        if (system == null && dashboard.has('system'))
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (oldAgent)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l10n.resourcesNeedAgent,
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

/// Set over the full screen's panels: each fills its share of the screen and
/// scrolls inside, instead of taking its place in a list.
class _Filling extends InheritedWidget {
  const _Filling({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Filling>() != null;

  @override
  bool updateShouldNotify(_Filling oldWidget) => false;
}

/// A panel in the list, spaced like the dashboard's; or on the full screen,
/// one that fills its place.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, this.trailing, required this.child});

  final String title;
  final IconData icon;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => _Filling.of(context)
      ? FullPanel(title: title, icon: icon, trailing: trailing, child: child)
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Panel(title: title, icon: icon, trailing: trailing, child: child),
        );
}

/// A label and its value, on one line.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    // The label keeps its words whole; the value takes the rest and wraps.
    child: LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * 0.45),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Palette.of(context).muted, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 13, fontFeatures: tabular),
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------

class _ServerPanel extends StatelessWidget {
  const _ServerPanel({required this.dashboard, required this.hardware});

  final Dashboard dashboard;
  final Hardware? hardware;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final hardware = this.hardware;
    final system = dashboard.system;
    final version = hardware?.unraidVersion ?? dashboard.array?.version;
    final board = [?hardware?.boardVendor, ?hardware?.boardName].join(' ');
    final bios = [?hardware?.biosVersion, ?hardware?.biosDate].join(' · ');
    return _Section(
      title: l10n.sectionServer,
      icon: Icons.dns_outlined,
      trailing: Pill(
        dashboard.connected ? l10n.live : l10n.offline,
        color: dashboard.connected ? p.green : p.amber,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hardware?.name case final name?)
            Text(name, style: Theme.of(context).textTheme.titleLarge),
          if (system != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: Text(
                l10n.uptime(formatDuration(system.uptime)),
                style: TextStyle(color: p.muted, fontFeatures: tabular),
              ),
            ),
          if (version != null) _Fact(l10n.unraidVersionLabel, version),
          if (hardware?.kernel case final kernel?) _Fact(l10n.kernel, kernel),
          if (board.isNotEmpty) _Fact(l10n.motherboard, board),
          if (bios.isNotEmpty) _Fact(l10n.bios, bios),
          if (dashboard.capabilities.agentVersion.isNotEmpty)
            _Fact(l10n.agentLabel, dashboard.capabilities.agentVersion),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _CpuPanel extends StatelessWidget {
  const _CpuPanel({required this.system, required this.hardware, required this.history});

  final SystemSnapshot system;
  final Hardware? hardware;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final l10n = context.l10n;
    final cpu = system.cpuPercent;
    final temperature = system.cpuTemperature;
    final hardware = this.hardware;
    final threads = system.threads;
    // Siblings side by side, as Unraid pairs them; one per row without the map.
    final cores = hardware != null && hardware.coreThreads.isNotEmpty
        ? hardware.coreThreads
        : [
            for (var index = 0; index < threads.length; index++) [index],
          ];
    if (_Filling.of(context)) return _fullCpu(context, cores);
    return _Section(
      title: l10n.cpu,
      icon: Icons.memory,
      trailing: temperature == null
          ? null
          : Pill(
              '${formatDecimal(temperature.celsius, 0)} °C',
              color: _sensorColor(p, temperature) ?? p.green,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hardware?.cpuModel case final model?)
            Text(model, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Shrinks rather than push the chart off a narrow panel.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          cpu == null ? '…' : formatPercent(cpu),
                          style: d.figure(p, 34).copyWith(color: p.level((cpu ?? 0) / 100)),
                        ),
                        Text(
                          hardware == null
                              ? l10n.threads(system.cores)
                              : l10n.coresThreads(hardware.cpuCores, hardware.cpuThreads),
                          style: cardCaption(context),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 76),
                    child: Sparkline(
                      lines: [(history.cpu, p.accent)],
                      capacity: SystemHistory.length,
                      max: 100,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (index, label) in ['1 min', '5 min', '15 min'].indexed) ...[
                if (index > 0) const SizedBox(width: 12),
                Expanded(
                  child: _LoadMeter(
                    label: label,
                    value: system.load[index],
                    threads: math.max(1, system.cores),
                  ),
                ),
              ],
            ],
          ),
          if (system.mhz != null || hardware?.cpuMaxMhz != null) ...[
            const SizedBox(height: 10),
            if (system.mhz case final mhz?)
              _Fact(l10n.clockNow, '${formatDecimal(mhz / 1000, 2)} GHz'),
            if (hardware?.cpuMaxMhz case final mhz?)
              _Fact(l10n.clockMax, '${formatDecimal(mhz / 1000, 2)} GHz'),
          ],
          if (threads.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(l10n.perThread, style: d.heading(p)),
            const SizedBox(height: 8),
            _ThreadGrid(cores: cores, threads: threads),
          ],
        ],
      ),
    );
  }
}

/// The CPU lying down: the threads come first, with the figures that
/// matter in one line above them and the clock and load beside.
extension on _CpuPanel {
  Widget _fullCpu(BuildContext context, List<List<int>> cores) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final l10n = context.l10n;
    final cpu = system.cpuPercent;
    final temperature = system.cpuTemperature;
    final hardware = this.hardware;
    final caption = cardCaption(context);
    final load = system.load.map((value) => formatDecimal(value, 2)).join(' / ');
    return _Section(
      title: l10n.cpu,
      icon: Icons.memory,
      trailing: temperature == null
          ? null
          : Pill(
              '${formatDecimal(temperature.celsius, 0)} °C',
              color: _sensorColor(p, temperature) ?? p.green,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 52,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          cpu == null ? '…' : formatPercent(cpu),
                          style: d.figure(p, 30).copyWith(color: p.level((cpu ?? 0) / 100)),
                        ),
                        Text(
                          [
                            if (hardware != null)
                              l10n.coresThreads(hardware.cpuCores, hardware.cpuThreads)
                            else
                              l10n.threads(system.cores),
                            if (system.mhz case final mhz?) '${formatDecimal(mhz / 1000, 2)} GHz',
                          ].join(' · '),
                          style: caption,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Sparkline(
                    lines: [(history.cpu, p.accent)],
                    capacity: SystemHistory.length,
                    max: 100,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(l10n.load(load), style: caption, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (system.threads.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(l10n.perThread, style: d.heading(p)),
            const SizedBox(height: 4),
            _ThreadGrid(cores: cores, threads: system.threads),
          ],
        ],
      ),
    );
  }
}

class _LoadMeter extends StatelessWidget {
  const _LoadMeter({required this.label, required this.value, required this.threads});

  final String label;
  final double value;
  final int threads;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final fraction = value / threads;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$label  ', style: cardCaption(context)),
                TextSpan(
                  text: formatDecimal(value, 2),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.level(fraction, base: p.green),
                    fontFeatures: tabular,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Bar(
          fraction: fraction,
          color: p.level(fraction, base: p.green),
          height: 5,
        ),
      ],
    );
  }
}

/// Every logical CPU's use, a row per physical core: `CPU 0 · 4` and a bar
/// for each of its threads, as the Unraid dashboard shows them.
class _ThreadGrid extends StatelessWidget {
  const _ThreadGrid({required this.cores, required this.threads});

  final List<List<int>> cores;
  final List<double?> threads;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 640 ? 2 : 1;
      final rows = [for (final core in cores) _CoreRow(threads: core, usage: threads)];
      if (columns == 1) return Column(children: rows);
      final half = (rows.length / 2).ceil();
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Column(children: rows.sublist(0, half))),
          const SizedBox(width: 20),
          Expanded(child: Column(children: rows.sublist(half))),
        ],
      );
    },
  );
}

class _CoreRow extends StatelessWidget {
  const _CoreRow({required this.threads, required this.usage});

  final List<int> threads;
  final List<double?> usage;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final caption = cardCaption(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              'CPU ${threads.join(' · ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: caption,
            ),
          ),
          for (final (index, thread) in threads.indexed) ...[
            if (index > 0) const SizedBox(width: 10),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Bar(
                      fraction: switch (thread < usage.length ? usage[thread] : null) {
                        final value? => value / 100,
                        null => 0,
                      },
                      color: p.level(
                        (thread < usage.length ? usage[thread] ?? 0 : 0) / 100,
                        base: p.accent,
                      ),
                      height: 7,
                    ),
                  ),
                  SizedBox(
                    width: 38,
                    child: Text(
                      switch (thread < usage.length ? usage[thread] : null) {
                        final value? => '${value.round()}%',
                        null => '…',
                      },
                      textAlign: TextAlign.end,
                      style: caption,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A label and its figure on one line. In a narrow panel the label is cut
/// short first, and the figure shrinks only when it alone would not fit.
class _LabelValue extends StatelessWidget {
  const _LabelValue({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.max(0, box.maxWidth * 0.7 - 6)),
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: value),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------

typedef _Part = ({String label, int bytes, Color color});

class _MemoryPanel extends StatelessWidget {
  const _MemoryPanel({required this.system});

  final SystemSnapshot system;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final total = system.memoryTotalBytes;
    final used = total > 0 ? system.memoryUsedBytes / total : 0.0;
    final memory = system.memory;
    final systemBytes = memory.systemBytes(total);
    final List<_Part> parts = [
      if (systemBytes != null) (label: l10n.memSystem, bytes: systemBytes, color: p.accent3),
      if (memory.vmsBytes case final bytes? when bytes > 0)
        (label: l10n.memVms, bytes: bytes, color: p.accent),
      if (memory.dockerBytes case final bytes? when bytes > 0)
        (label: l10n.memDocker, bytes: bytes, color: p.accent2),
      if (memory.zfsBytes case final bytes? when bytes > 0)
        (label: l10n.memZfs, bytes: bytes, color: p.amber),
      if (memory.cacheBytes case final bytes? when bytes > 0)
        (label: l10n.memCache, bytes: bytes, color: p.muted.withValues(alpha: 0.6)),
      if (memory.freeBytes case final bytes?)
        (label: l10n.memFree, bytes: bytes, color: p.surfaceHigh),
    ];
    return _Section(
      title: l10n.memory,
      icon: Icons.developer_board,
      trailing: Pill(formatPercent(used * 100), color: p.level(used, base: p.accent3)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.usedOf(formatMemory(system.memoryUsedBytes), formatMemory(total)),
            style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular),
          ),
          const SizedBox(height: 10),
          if (memory.freeBytes == null) ...[
            Bar(
              fraction: used,
              color: p.level(used, base: p.accent3),
              height: 10,
            ),
            const SizedBox(height: 8),
            Text(l10n.memoryNeedsAgent, style: cardCaption(context)),
          ] else ...[
            _StackedBar(parts: parts, total: total),
            const SizedBox(height: 12),
            _Legend(parts: parts),
          ],
        ],
      ),
    );
  }
}

/// The parts end to end, each as wide as its share.
class _StackedBar extends StatelessWidget {
  const _StackedBar({required this.parts, required this.total});

  final List<_Part> parts;
  final int total;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final shown = parts.where((part) => part.bytes > 0).toList();
    // Flex needs whole numbers; thousandths keep small parts visible.
    final flexes = [for (final part in shown) math.max(1, (part.bytes / total * 1000).round())];
    return ClipRRect(
      borderRadius: BorderRadius.circular(d.style == AppStyle.terminal ? 0 : 6),
      child: SizedBox(
        key: const Key('memory-bar'),
        height: 12,
        child: ColoredBox(
          color: p.surfaceHigh,
          // Stretched: a part has no child to give it a height of its own.
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, part) in shown.indexed)
                Expanded(
                  flex: flexes[index],
                  child: ColoredBox(color: part.color),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.parts});

  final List<_Part> parts;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 300 ? 2 : 1;
      final width = (box.maxWidth - (columns - 1) * 16) / columns;
      return Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          for (final part in parts)
            SizedBox(
              width: width,
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: part.color,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(color: Palette.of(context).border),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LabelValue(
                      label: part.label,
                      value: Text(
                        formatMemory(part.bytes),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular),
                      ),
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

// ---------------------------------------------------------------------------

class _ArrayPanel extends StatelessWidget {
  const _ArrayPanel({required this.disks});

  final List<Disk> disks;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final data = [
      for (final disk in disks)
        if (disk.type == 'Data') disk,
    ];
    final parity = disks.where((disk) => disk.type == 'Parity').length;
    final filesystems = [for (final disk in data) ?disk.filesystem];
    final size = filesystems.fold<int>(0, (sum, fs) => sum + fs.sizeBytes);
    final used = filesystems.fold<int>(0, (sum, fs) => sum + fs.usedBytes);
    final free = filesystems.fold<int>(0, (sum, fs) => sum + fs.freeBytes);
    final fraction = size > 0 ? used / size : 0.0;
    final pools = [
      for (final disk in disks)
        if (disk.type == 'Cache' && disk.filesystem != null) disk,
    ];
    return _Section(
      title: l10n.sectionArray,
      icon: Icons.storage,
      trailing: size > 0 ? Pill(formatPercent(fraction * 100), color: p.level(fraction)) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.diskCount(data.length + parity),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(l10n.dataAndParity(data.length, parity), style: cardCaption(context)),
          if (size > 0) ...[
            const SizedBox(height: 10),
            Bar(fraction: fraction, color: p.level(fraction), height: 10),
            const SizedBox(height: 6),
            // Side by side when they fit, the free space below when not.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 2,
              children: [
                Text(
                  l10n.usedOf(formatBytes(used), formatBytes(size)),
                  style: cardCaption(context),
                ),
                Text(l10n.freeAmount(formatBytes(free)), style: cardCaption(context)),
              ],
            ),
          ],
          if (pools.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(l10n.groupPools, style: Design.of(context).heading(p)),
            for (final pool in pools) _PoolRow(pool),
          ],
        ],
      ),
    );
  }
}

class _PoolRow extends StatelessWidget {
  const _PoolRow(this.pool);

  final Disk pool;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final fs = pool.filesystem!;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(pool.slot, overflow: TextOverflow.ellipsis)),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.usedOf(formatBytes(fs.usedBytes), formatBytes(fs.sizeBytes)),
                  style: cardCaption(context),
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Bar(fraction: fs.usedFraction, color: p.level(fs.usedFraction), height: 6),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Hot for a CPU or a board is far hotter than for a disk.
Color? _sensorColor(Palette p, Temperature sensor) => switch (sensor.celsius) {
  >= 85 => p.red,
  >= 70 => p.amber,
  _ => null,
};

class _TemperaturePanel extends StatelessWidget {
  const _TemperaturePanel({required this.system, required this.disks});

  final SystemSnapshot system;
  final List<Disk> disks;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final groups = [
      for (final (kind, name) in [
        (SensorKind.cpu, l10n.sensorCpu),
        (SensorKind.board, l10n.sensorBoard),
        (SensorKind.gpu, l10n.sensorGpu),
        (SensorKind.other, l10n.sensorOther),
      ])
        if (system.temperatures.where((sensor) => sensor.kind == kind).toList() case final sensors
            when sensors.isNotEmpty)
          (name, sensors),
    ];
    final measured = [
      for (final disk in disks)
        if (disk.type != 'Flash') disk,
    ];
    Widget row(String label, String value, Color? color) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: _LabelValue(
        label: label,
        value: Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: color ?? p.green,
            fontFeatures: tabular,
          ),
        ),
      ),
    );
    return _Section(
      title: l10n.sectionTemperatures,
      icon: Icons.thermostat,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (groups.isEmpty) Text(l10n.noSensors, style: cardCaption(context)),
          for (final (index, (name, sensors)) in groups.indexed) ...[
            if (index > 0) const SizedBox(height: 10),
            Text(name, style: d.heading(p)),
            const SizedBox(height: 4),
            for (final sensor in sensors)
              row(sensor.label, '${formatDecimal(sensor.celsius, 1)} °C', _sensorColor(p, sensor)),
          ],
          if (measured.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(l10n.sectionDisks, style: d.heading(p)),
            const SizedBox(height: 4),
            for (final disk in measured)
              if (disk.spunDown || disk.temperatureCelsius == null)
                row(disk.slot, l10n.spunDown, p.muted)
              else
                row(
                  disk.slot,
                  '${disk.temperatureCelsius} °C',
                  temperatureColor(colors, disk.temperatureCelsius),
                ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Full screen

/// The resources lying down: the CPU and each thread, the memory and the
/// array, the machine in full and its temperatures, side by side.
class ResourcesFullScreen extends ConsumerWidget {
  const ResourcesFullScreen({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final server = ref.watch(serverProvider(serverId));
    final dashboard = ref.watch(dashboardProvider(serverId));
    final hardware = ref.watch(hardwareProvider(serverId)).value;
    final system = dashboard.value?.system;
    return FullScreenFrame(
      header: (context, now, close) => FullScreenHeader(
        title: server?.name ?? '',
        icon: Icons.speed,
        details: [
          l10n.tabResources,
          ?hardware?.cpuModel,
          if (system != null) l10n.uptime(formatDuration(system.uptime)),
        ].join(' · '),
        connected: dashboard.value?.connected ?? true,
        now: now,
        onClose: close,
      ),
      body: server == null
          ? Center(child: Text(l10n.serverRemoved))
          : liveBody(
              dashboard,
              onRetry: () {
                ref.invalidate(dashboardProvider(serverId));
                ref.invalidate(hardwareProvider(serverId));
              },
              builder: (dashboard) => _Filling(
                child: _FullResources(
                  dashboard: dashboard,
                  hardware: hardware,
                  history: ref.watch(systemHistoryProvider(serverId)),
                ),
              ),
            ),
    );
  }
}

class _FullResources extends StatelessWidget {
  const _FullResources({required this.dashboard, required this.hardware, required this.history});

  final Dashboard dashboard;
  final Hardware? hardware;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final system = dashboard.system;
    final disks = dashboard.disks;
    const gap = SizedBox.square(dimension: 10);
    Widget waiting(String title, IconData icon) => FullPanel(
      title: title,
      icon: icon,
      scroll: false,
      child: const Center(child: CircularProgressIndicator()),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: system == null
              ? waiting(l10n.cpu, Icons.memory)
              : _CpuPanel(system: system, hardware: hardware, history: history),
        ),
        gap,
        Expanded(
          flex: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 3,
                child: system == null
                    ? waiting(l10n.memory, Icons.developer_board)
                    : _MemoryPanel(system: system),
              ),
              gap,
              Expanded(
                flex: 2,
                child: disks == null
                    ? waiting(l10n.sectionArray, Icons.storage)
                    : _ArrayPanel(disks: disks),
              ),
            ],
          ),
        ),
        gap,
        Expanded(
          flex: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 3,
                child: _HardwarePanel(dashboard: dashboard, hardware: hardware),
              ),
              gap,
              Expanded(
                flex: 2,
                child: system == null
                    ? waiting(l10n.sectionTemperatures, Icons.thermostat)
                    : _TemperaturePanel(system: system, disks: disks ?? const []),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// `L1 32 + 32 KiB · L2 256 KiB · L3 16 MiB`, leaving out what is unknown.
String _caches(CpuCaches cache) {
  // Caches come in whole sizes: `32 KiB`, `16 MiB`.
  String size(int kib) => switch (kib) {
    < 1024 => '$kib KiB',
    _ when kib % 1024 == 0 => '${kib ~/ 1024} MiB',
    _ => '${formatDecimal(kib / 1024, 1)} MiB',
  };
  return [
    if (cache.l1d != null || cache.l1i != null)
      'L1 ${[?cache.l1d, ?cache.l1i].map(size).join(' + ')}',
    if (cache.l2 case final kib?) 'L2 ${size(kib)}',
    if (cache.l3 case final kib?) 'L3 ${size(kib)}',
  ].join(' · ');
}

/// The machine in full: the server's versions, then its CPU, board and what
/// it offers VMs.
class _HardwarePanel extends StatelessWidget {
  const _HardwarePanel({required this.dashboard, required this.hardware});

  final Dashboard dashboard;
  final Hardware? hardware;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final l10n = context.l10n;
    final hardware = this.hardware;
    final version = hardware?.unraidVersion ?? dashboard.array?.version;
    final machine = [?hardware?.systemVendor, ?hardware?.systemName].join(' ');
    final board = [?hardware?.boardVendor, ?hardware?.boardName].join(' ');
    final bios = [?hardware?.biosVersion, ?hardware?.biosDate].join(' · ');
    String ghz(int mhz) => formatDecimal(mhz / 1000, 2);
    final clock = switch ((hardware?.cpuMinMhz, hardware?.cpuMaxMhz)) {
      (final min?, final max?) => '${ghz(min)} – ${ghz(max)} GHz',
      (null, final max?) => '${ghz(max)} GHz',
      _ => null,
    };
    final caches = hardware == null ? '' : _caches(hardware.cache);
    // Only an agent that reads them says whether IOMMU is on.
    final knowsVirtualization = hardware?.iommu != null;
    return _Section(
      title: l10n.sectionHardware,
      icon: Icons.developer_board_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (version != null) _Fact(l10n.unraidVersionLabel, version),
          if (hardware?.kernel case final kernel?) _Fact(l10n.kernel, kernel),
          if (dashboard.capabilities.agentVersion.isNotEmpty)
            _Fact(l10n.agentLabel, dashboard.capabilities.agentVersion),
          if (machine.isNotEmpty) _Fact(l10n.machineLabel, machine),
          if (board.isNotEmpty) _Fact(l10n.motherboard, board),
          if (bios.isNotEmpty) _Fact(l10n.bios, bios),
          if (hardware != null) ...[
            const SizedBox(height: 8),
            Text(l10n.cpu, style: d.heading(p)),
            const SizedBox(height: 2),
            if (hardware.cpuModel case final model?) _Fact(l10n.cpu, model),
            if (hardware.cpuSockets > 1) _Fact(l10n.cpuSockets, '${hardware.cpuSockets}'),
            _Fact(l10n.coresLabel, l10n.coresThreads(hardware.cpuCores, hardware.cpuThreads)),
            if (clock != null) _Fact(l10n.clockRange, clock),
            if (caches.isNotEmpty) _Fact(l10n.cpuCache, caches),
            if (knowsVirtualization) ...[
              _Fact(l10n.virtualizationLabel, hardware.virtualization ?? l10n.featureMissing),
              _Fact(l10n.iommuLabel, hardware.iommu! ? l10n.featureOn : l10n.featureOff),
            ],
            if (hardware.memoryTotalBytes > 0)
              _Fact(l10n.installedMemory, formatMemory(hardware.memoryTotalBytes)),
            if (!knowsVirtualization)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.hardwareNeedsAgent, style: cardCaption(context)),
              ),
          ],
        ],
      ),
    );
  }
}
