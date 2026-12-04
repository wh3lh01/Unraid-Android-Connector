import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/docker.dart';
import '../core/overview.dart';
import '../core/servers.dart';
import '../core/vms.dart';
import '../l10n/l10n.dart';
import 'card_bodies.dart';
import 'docker_screens.dart';
import 'format.dart';
import 'full_screen.dart';
import 'server_screen.dart';
import 'ui.dart';
import 'vm_screens.dart';

/// The full screen of one kind of guest: the frame, its heading and the
/// overview's live channel, which brings the host's totals along.
class _GuestFullScreen extends ConsumerWidget {
  const _GuestFullScreen({
    required this.serverId,
    required this.openedByRotation,
    required this.title,
    required this.icon,
    required this.details,
    required this.body,
  });

  final String serverId;
  final bool openedByRotation;
  final String title;
  final IconData icon;
  final String Function(Overview overview) details;
  final Widget Function(Overview overview) body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final server = ref.watch(serverProvider(serverId));
    final overview = ref.watch(overviewProvider(serverId));
    return FullScreenFrame(
      openedByRotation: openedByRotation,
      header: (context, now, close) => FullScreenHeader(
        title: server?.name ?? '',
        icon: icon,
        details: [
          title,
          if (overview.value case final value?) details(value),
        ].where((part) => part.isNotEmpty).join(' · '),
        connected: overview.value?.connected ?? true,
        now: now,
        onClose: close,
      ),
      body: server == null
          ? Center(child: Text(l10n.serverRemoved))
          : liveBody(
              overview,
              onRetry: () => ref.invalidate(overviewProvider(serverId)),
              builder: body,
            ),
    );
  }
}

/// A figure across the top: a label over its value, and a bar when it is a share.
class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, this.fraction, this.color});

  final String label;
  final String value;
  final double? fraction;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    return Surface(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: cardCaption(context)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                softWrap: false,
                style: d.figure(p, 20).copyWith(color: color),
              ),
            ),
            if (fraction != null) ...[
              const SizedBox(height: 6),
              Bar(fraction: fraction, color: color ?? p.accent, height: 4),
            ],
          ],
        ),
      ),
    );
  }
}

/// The figures side by side, all as tall as the tallest.
Widget _metrics(List<Widget> metrics) => IntrinsicHeight(
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, metric) in metrics.indexed) ...[
        if (index > 0) const SizedBox(width: 10),
        Expanded(child: metric),
      ],
    ],
  ),
);

/// Cards in as many columns as fit, then the stopped ones in a row of chips.
Widget _guests({
  required List<Widget> cards,
  required List<Widget> stopped,
  required String stoppedTitle,
  required String empty,
  double cardWidth = 250,
}) => LayoutBuilder(
  builder: (context, box) {
    if (cards.isEmpty && stopped.isEmpty) {
      return Center(child: Text(empty, style: cardCaption(context)));
    }
    const spacing = 10.0;
    final columns = math.max(1, ((box.maxWidth + spacing) / (cardWidth + spacing)).floor());
    final width = (box.maxWidth - (columns - 1) * spacing) / columns;
    final p = Palette.of(context);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [for (final card in cards) SizedBox(width: width, child: card)],
          ),
          if (stopped.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(stoppedTitle, style: Design.of(context).heading(p)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: stopped),
          ],
        ],
      ),
    );
  },
);

/// A stopped guest: its state's dot and its name.
class _StoppedChip extends StatelessWidget {
  const _StoppedChip({required this.color, required this.name, this.leading});

  final Color color;
  final String name;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Surface(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusDot(color, size: 8),
          const SizedBox(width: 8),
          if (leading != null) ...[leading!, const SizedBox(width: 6)],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    ),
  );
}

/// A labelled bar with its figure at the end; empty until there is a figure,
/// rather than the bar that moves while waiting.
class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value, required this.fraction, this.color});

  final String label;
  final String value;
  final double? fraction;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final caption = cardCaption(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(width: 34, child: Text(label, style: caption)),
          Expanded(
            child: Bar(fraction: fraction ?? 0, color: color ?? p.level(fraction ?? 0), height: 6),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(value, style: caption.copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A guest's card: its picture, name and state, then its meters.
class _GuestCard extends StatelessWidget {
  const _GuestCard({
    required this.leading,
    required this.name,
    required this.state,
    required this.stateColor,
    required this.children,
  });

  final Widget leading;
  final String name;
  final String state;
  final Color stateColor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Surface(
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      state,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: cardCaption(context).copyWith(color: stateColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          ...children,
        ],
      ),
    ),
  );
}

String _rates(int? down, int? up, String Function(int) format) =>
    '↓ ${down == null ? '…' : format(down)}  ↑ ${up == null ? '…' : format(up)}';

int? _sum(Iterable<int?> values) {
  final known = values.whereType<int>();
  return known.isEmpty ? null : known.fold<int>(0, (sum, value) => sum + value);
}

// ---------------------------------------------------------------------------

/// The containers lying down: their totals, a card for each running one with
/// its CPU, memory, network and disk, and the stopped ones after them.
class DockerFullScreen extends StatelessWidget {
  const DockerFullScreen({required this.serverId, this.openedByRotation = false, super.key});

  final String serverId;
  final bool openedByRotation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _GuestFullScreen(
      serverId: serverId,
      openedByRotation: openedByRotation,
      title: l10n.tabDocker,
      icon: Icons.widgets_outlined,
      details: (overview) => switch (overview.docker.containers) {
        final containers? => l10n.runningCount(
          containers.where((container) => container.isRunning).length,
          containers.length,
        ),
        null => '',
      },
      body: (overview) => _DockerBoard(overview),
    );
  }
}

class _DockerBoard extends StatelessWidget {
  const _DockerBoard(this.overview);

  final Overview overview;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final view = overview.docker;
    if (!view.available) {
      return Center(child: Text(l10n.dockerUnavailable, textAlign: TextAlign.center));
    }
    final containers = view.containers;
    if (containers == null) return const Center(child: CircularProgressIndicator());
    final system = overview.dashboard.system;
    double cpuOf(DockerContainer container) => view.stats[container.name]?.cpuPercent ?? -1;
    final running = containers.where((container) => container.isRunning).toList()
      ..sort((a, b) {
        final byCpu = cpuOf(b).compareTo(cpuOf(a));
        return byCpu != 0 ? byCpu : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final stopped = containers.where((container) => !container.isRunning).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final stats = [for (final container in running) ?view.stats[container.name]];
    final cpus = math.max(1, system?.cores ?? 1);
    final cpu = stats.isEmpty
        ? null
        : stats.fold<double>(0, (sum, entry) => sum + (entry.cpuPercent ?? 0)) / cpus;
    final memory = stats.isEmpty ? null : _sum(stats.map((entry) => entry.memoryBytes));
    final hostMemory = system?.memoryTotalBytes ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!overview.connected)
          const Padding(padding: EdgeInsets.only(bottom: 8), child: ReconnectingBanner()),
        _metrics([
          _Metric(
            label: l10n.filterRunning,
            value: '${running.length}/${containers.length}',
            color: p.green,
          ),
          _Metric(
            label: l10n.cpu,
            value: cpu == null ? '…' : formatPercent(cpu),
            fraction: cpu == null ? null : cpu / 100,
            color: p.accent,
          ),
          _Metric(
            label: l10n.dockerMemoryTotal,
            value: memory == null ? '…' : formatMemory(memory),
            fraction: memory == null || hostMemory <= 0 ? null : memory / hostMemory,
            color: p.accent3,
          ),
          _Metric(
            label: l10n.network,
            value: _rates(
              _sum(stats.map((entry) => entry.rxBytesPerSecond)),
              _sum(stats.map((entry) => entry.txBytesPerSecond)),
              formatBitRate,
            ),
          ),
          _Metric(
            label: l10n.diskIo,
            value: _rates(
              _sum(stats.map((entry) => entry.readBytesPerSecond)),
              _sum(stats.map((entry) => entry.writeBytesPerSecond)),
              formatByteRate,
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Expanded(
          child: _guests(
            empty: l10n.noContainers,
            stoppedTitle: '${l10n.filterStopped} (${stopped.length})',
            cards: [
              for (final container in running)
                _ContainerCard(
                  container: container,
                  stats: view.stats[container.name],
                  hostMemory: hostMemory,
                ),
            ],
            stopped: [
              for (final container in stopped)
                _StoppedChip(color: stateColor(p, container), name: container.name),
            ],
          ),
        ),
      ],
    );
  }
}

class _ContainerCard extends StatelessWidget {
  const _ContainerCard({required this.container, required this.stats, required this.hostMemory});

  final DockerContainer container;
  final ContainerStats? stats;
  final int hostMemory;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final stats = this.stats;
    final health = healthLabel(l10n, container.health);
    final cpu = stats?.cpuPercent;
    // A limit lower than the host's is what the container can reach.
    final limit = switch (stats?.memoryLimitBytes) {
      final limit? when limit > 0 && (hostMemory <= 0 || limit < hostMemory) => limit,
      _ => hostMemory,
    };
    return _GuestCard(
      leading: ContainerIcon(container: container, size: 32),
      name: container.name,
      state: [stateLabel(l10n, container.state), ?health].join(' · '),
      stateColor: stateColor(p, container),
      children: [
        _Meter(
          label: l10n.cpu,
          value: cpu == null ? '…' : formatPercent(cpu),
          // As `docker stats`: 100 is one whole core.
          fraction: cpu == null ? null : math.min(1, cpu / 100),
        ),
        _Meter(
          label: 'RAM',
          value: stats == null ? '…' : formatMemory(stats.memoryBytes),
          fraction: stats == null || limit <= 0 ? null : stats.memoryBytes / limit,
          color: p.accent3,
        ),
        const SizedBox(height: 6),
        Text(
          '${l10n.network} ${_rates(stats?.rxBytesPerSecond, stats?.txBytesPerSecond, formatBitRate)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: cardCaption(context),
        ),
        Text(
          '${l10n.diskIo} ${_rates(stats?.readBytesPerSecond, stats?.writeBytesPerSecond, formatByteRate)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: cardCaption(context),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

/// The VMs lying down: what the running ones hold, then a card for each with
/// its icon, CPU and memory.
class VmsFullScreen extends StatelessWidget {
  const VmsFullScreen({required this.serverId, this.openedByRotation = false, super.key});

  final String serverId;
  final bool openedByRotation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _GuestFullScreen(
      serverId: serverId,
      openedByRotation: openedByRotation,
      title: l10n.tabVms,
      icon: Icons.computer_outlined,
      details: (overview) => switch (overview.vms.vms) {
        final vms? => l10n.runningCount(vms.where((vm) => vm.isRunning).length, vms.length),
        null => '',
      },
      body: (overview) => _VmBoard(overview, serverId: serverId),
    );
  }
}

class _VmBoard extends StatelessWidget {
  const _VmBoard(this.overview, {required this.serverId});

  final Overview overview;
  final String serverId;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final view = overview.vms;
    if (!view.available) {
      return Center(child: Text(l10n.vmsUnavailable, textAlign: TextAlign.center));
    }
    final vms = view.vms;
    if (vms == null) return const Center(child: CircularProgressIndicator());
    int byName(Vm a, Vm b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    // Paused and crashed ones still hold what they were given: they come first.
    final on = vms.where((vm) => vm.state != VmState.shutoff).toList()..sort(byName);
    final off = vms.where((vm) => vm.state == VmState.shutoff).toList()..sort(byName);
    final running = vms.where((vm) => vm.isRunning).toList();
    final vcpus = running.fold<int>(0, (sum, vm) => sum + (vm.vcpus ?? 0));
    final memory = running.fold<int>(0, (sum, vm) => sum + (vm.memoryBytes ?? 0));
    final system = overview.dashboard.system;
    final hostMemory = system?.memoryTotalBytes ?? 0;
    final cores = system?.cores ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!overview.connected)
          const Padding(padding: EdgeInsets.only(bottom: 8), child: ReconnectingBanner()),
        _metrics([
          _Metric(label: l10n.vmFilterOn, value: '${running.length}/${vms.length}', color: p.green),
          _Metric(
            label: l10n.vcpus,
            value: cores > 0 ? '$vcpus / $cores' : '$vcpus',
            fraction: cores > 0 ? math.min(1, vcpus / cores) : null,
            color: p.accent,
          ),
          _Metric(
            label: l10n.memory,
            value: formatMemory(memory),
            fraction: hostMemory > 0 ? math.min(1, memory / hostMemory) : null,
            color: p.accent3,
          ),
          if (system?.cpuPercent case final cpu?)
            _Metric(
              label: l10n.cpu,
              value: formatPercent(cpu),
              fraction: cpu / 100,
              color: p.level(cpu / 100, base: p.accent),
            ),
        ]),
        const SizedBox(height: 10),
        Expanded(
          child: _guests(
            empty: l10n.noVms,
            stoppedTitle: '${l10n.vmFilterOff} (${off.length})',
            cardWidth: 260,
            cards: [
              for (final vm in on) _VmCard(serverId: serverId, vm: vm, stats: view.stats[vm.uuid]),
            ],
            stopped: [
              for (final vm in off)
                _StoppedChip(
                  color: vmStateColor(p, vm.state),
                  name: vm.name,
                  leading: VmIcon(serverId: serverId, vm: vm, size: 20),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VmCard extends StatelessWidget {
  const _VmCard({required this.serverId, required this.vm, required this.stats});

  final String serverId;
  final Vm vm;
  final VmStats? stats;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final cpu = stats?.cpuPercent;
    final used = stats?.memoryBytes;
    final total = vm.memoryBytes;
    return _GuestCard(
      leading: VmIcon(serverId: serverId, vm: vm, size: 44),
      name: vm.name,
      state: [
        vmStateLabel(l10n, vm.state),
        if (vm.vcpus case final vcpus?) l10n.vcpuCount(vcpus),
      ].join(' · '),
      stateColor: vmStateColor(p, vm.state),
      children: [
        _Meter(
          label: l10n.cpu,
          value: vm.isRunning && cpu != null ? formatPercent(cpu) : '–',
          // Of the VM's own vCPUs.
          fraction: vm.isRunning && cpu != null ? math.min(1, cpu / 100) : null,
        ),
        _Meter(
          label: 'RAM',
          value: switch ((used, total)) {
            (final used?, final total?) => l10n.vmMemoryInUse(
              formatMemory(used),
              formatMemory(total),
            ),
            (null, final total?) => formatMemory(total),
            _ => '–',
          },
          fraction: used != null && total != null && total > 0 ? used / total : null,
          color: p.accent3,
        ),
      ],
    );
  }
}
