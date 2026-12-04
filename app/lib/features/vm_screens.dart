import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/agent_client.dart';
import '../core/server_profile.dart';
import '../core/servers.dart';
import '../core/vms.dart';
import '../l10n/l10n.dart';
import 'error_text.dart';
import 'format.dart';
import 'server_screen.dart';
import 'ui.dart';

String describeVmError(AppLocalizations l10n, Object error) => switch (error) {
  AgentException(statusCode: 403) => l10n.viewOnlyDevice,
  AgentException(statusCode: 404) => l10n.vmGone,
  AgentException(statusCode: 409) => l10n.vmRefused,
  AgentException(statusCode: 502) => l10n.vmUnexpected,
  AgentException(statusCode: 503) => l10n.vmManagerNotRunning,
  _ => describeError(l10n, error),
};

String vmStateLabel(AppLocalizations l10n, VmState state) => switch (state) {
  VmState.running => l10n.vmRunning,
  VmState.blocked => l10n.vmBlocked,
  VmState.paused => l10n.vmPaused,
  VmState.shuttingDown => l10n.vmShuttingDown,
  VmState.shutoff => l10n.vmShutoff,
  VmState.crashed => l10n.vmCrashed,
  VmState.suspended => l10n.vmSuspended,
  VmState.unknown => l10n.stateUnknown,
};

Color vmStateColor(Palette p, VmState state) => switch (state) {
  VmState.running || VmState.blocked => p.green,
  VmState.paused || VmState.shuttingDown || VmState.suspended => p.amber,
  VmState.crashed => p.red,
  _ => p.muted,
};

String _resources(AppLocalizations l10n, Vm vm) => [
  if (vm.vcpus != null) l10n.vcpuCount(vm.vcpus!),
  if (vm.memoryBytes != null) formatMemory(vm.memoryBytes!),
].join(' · ');

enum _Filter { all, running, stopped }

// ---------------------------------------------------------------------------

class VmsTab extends ConsumerStatefulWidget {
  const VmsTab({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<VmsTab> createState() => _VmsTabState();
}

class _VmsTabState extends ConsumerState<VmsTab> {
  var _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = widget.serverId;
    return liveBody(
      ref.watch(vmsProvider(id)),
      onRetry: () => ref.invalidate(vmsProvider(id)),
      builder: (view) {
        if (!view.available) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(l10n.vmsUnavailable, textAlign: TextAlign.center),
            ),
          );
        }
        final all = view.vms;
        if (all == null) return const Center(child: CircularProgressIndicator());
        final running = all.where((vm) => vm.isRunning).length;
        final shown = switch (_filter) {
          _Filter.all => all,
          _Filter.running => all.where((vm) => vm.state != VmState.shutoff).toList(),
          _Filter.stopped => all.where((vm) => vm.state == VmState.shutoff).toList(),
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
                  ButtonSegment(value: _Filter.all, label: Text(l10n.vmFilterAll)),
                  ButtonSegment(value: _Filter.running, label: Text(l10n.vmFilterOn)),
                  ButtonSegment(value: _Filter.stopped, label: Text(l10n.vmFilterOff)),
                ],
                selected: {_filter},
                onSelectionChanged: (selected) => setState(() => _filter = selected.first),
              ),
            ),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.noVms, textAlign: TextAlign.center),
              )
            else
              StyledCard(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  children: [
                    for (final vm in shown)
                      VmTile(
                        serverId: id,
                        vm: vm,
                        stats: view.stats[vm.uuid],
                        onTap: () => context.push('/servers/$id/vms/${vm.uuid}'),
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

/// The icon chosen for the VM in Unraid's VM manager, or a plain one.
class VmIcon extends ConsumerWidget {
  const VmIcon({required this.serverId, required this.vm, this.size = 36, super.key});

  final String serverId;
  final Vm vm;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = vm.icon;
    final bytes = file == null ? null : ref.watch(vmIconProvider((serverId, file))).value;
    final fallback = Icon(Icons.computer_outlined, size: size * 0.85);
    final picture = bytes == null
        ? fallback
        : Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
            // A stopped VM's icon is dimmed, as in the WebUI.
            opacity: AlwaysStoppedAnimation(vm.state == VmState.shutoff ? 0.55 : 1),
            errorBuilder: (_, _, _) => fallback,
          );
    return SizedBox.square(
      dimension: size,
      child: Center(child: picture),
    );
  }
}

class VmTile extends StatelessWidget {
  const VmTile({required this.serverId, required this.vm, this.stats, this.onTap, super.key});

  final String serverId;
  final Vm vm;
  final VmStats? stats;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cpu = stats?.cpuPercent;
    return ListTile(
      onTap: onTap,
      leading: VmIcon(serverId: serverId, vm: vm),
      title: Text(vm.name, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          vmStateLabel(l10n, vm.state),
          if (vm.isRunning && cpu != null) '${l10n.cpu} ${formatPercent(cpu)}',
          _resources(l10n, vm),
        ].where((part) => part.isNotEmpty).join(' · '),
      ),
      trailing: StatusDot(vmStateColor(Palette.of(context), vm.state)),
    );
  }
}

// ---------------------------------------------------------------------------

class VmScreen extends ConsumerStatefulWidget {
  const VmScreen({required this.serverId, required this.uuid, super.key});

  final String serverId;
  final String uuid;

  @override
  ConsumerState<VmScreen> createState() => _VmScreenState();
}

class _VmScreenState extends ConsumerState<VmScreen> {
  VmAction? _running;

  String get _id => widget.serverId;

  Future<bool> _confirm(Vm vm, VmAction action) async {
    if (action == VmAction.start || action == VmAction.resume) return true;
    if (action == VmAction.forceStop) {
      return await showDialog<bool>(
            context: context,
            builder: (context) => _ForceStopDialog(name: vm.name),
          ) ==
          true;
    }
    final l10n = context.l10n;
    final (verb, detail) = switch (action) {
      VmAction.shutdown => (l10n.vmShutdown, l10n.vmShutdownDetail),
      VmAction.reboot => (l10n.vmReboot, l10n.vmRebootDetail),
      _ => (l10n.vmPause, l10n.vmPauseDetail),
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.actionQuestion(verb, vm.name)),
        content: Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(verb)),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _act(Vm vm, VmAction action) async {
    if (!await _confirm(vm, action) || !mounted) return;
    final l10n = context.l10n;
    setState(() => _running = action);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await runVmAction(ref, _id, vm.uuid, action);
      final done = !result.changed
          ? l10n.vmNothingToDo
          : switch (action) {
              VmAction.start => l10n.vmStarted,
              VmAction.shutdown => l10n.vmShutdownRequested,
              VmAction.reboot => l10n.vmRebootRequested,
              VmAction.pause => l10n.vmPausedDone,
              VmAction.resume => l10n.vmResumed,
              VmAction.forceStop => l10n.vmForcedOff,
            };
      messenger.showSnackBar(SnackBar(content: Text(l10n.doneMessage(vm.name, done))));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeVmError(l10n, error))));
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final server = ref.watch(serverProvider(_id));
    final view = ref.watch(vmsProvider(_id));
    return Scaffold(
      appBar: AppBar(title: Text(view.value?.vm(widget.uuid)?.name ?? 'VM')),
      body: server == null
          ? Center(child: Text(l10n.serverRemoved))
          : liveBody(
              view,
              onRetry: () => ref.invalidate(vmsProvider(_id)),
              builder: (view) {
                if (view.vms == null) return const Center(child: CircularProgressIndicator());
                final vm = view.vm(widget.uuid);
                if (vm == null) return Center(child: Text(l10n.vmGone));
                return _details(context, server, view, vm);
              },
            ),
    );
  }

  Widget _details(BuildContext context, ServerProfile server, VmView view, Vm vm) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final stats = view.stats[vm.uuid];
    final operator = server.role == Role.operator;
    final busy = _running != null;

    Widget actionButton(VmAction action, IconData icon, String label, {bool danger = false}) {
      final shownIcon = _running == action
          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(icon);
      final onPressed = busy ? null : () => _act(vm, action);
      return danger
          ? OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: colors.error),
              onPressed: onPressed,
              icon: shownIcon,
              label: Text(label),
            )
          : FilledButton.tonalIcon(onPressed: onPressed, icon: shownIcon, label: Text(label));
    }

    final actions = [
      if (vm.allows(VmAction.start)) actionButton(VmAction.start, Icons.play_arrow, l10n.vmStart),
      if (vm.allows(VmAction.resume))
        actionButton(VmAction.resume, Icons.play_arrow, l10n.vmResume),
      if (vm.allows(VmAction.shutdown))
        actionButton(VmAction.shutdown, Icons.power_settings_new, l10n.vmShutdown),
      if (vm.allows(VmAction.reboot))
        actionButton(VmAction.reboot, Icons.restart_alt, l10n.vmReboot),
      if (vm.allows(VmAction.pause)) actionButton(VmAction.pause, Icons.pause, l10n.vmPause),
      if (vm.allows(VmAction.forceStop))
        actionButton(VmAction.forceStop, Icons.power_off, l10n.vmForceStop, danger: true),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        if (!view.connected) const ReconnectingBanner(),
        StyledCard(
          child: ListTile(
            leading: VmIcon(serverId: _id, vm: vm, size: 44),
            title: Text(
              vmStateLabel(l10n, vm.state),
              style: TextStyle(color: vmStateColor(Palette.of(context), vm.state)),
            ),
            subtitle: Text(_resources(l10n, vm)),
          ),
        ),
        if (vm.isRunning)
          StyledCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Row(
                    l10n.cpu,
                    stats?.cpuPercent == null ? '…' : formatPercent(stats!.cpuPercent!),
                  ),
                  _Row(
                    l10n.memory,
                    stats?.memoryBytes == null ? '…' : formatMemory(stats!.memoryBytes!),
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.cpuVmHint, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        if (!operator)
          Padding(padding: const EdgeInsets.all(8), child: Text(l10n.viewerNoActions))
        else if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: actions),
          ),
        StyledCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(l10n.vmStartsAutomatically, vm.autostart ? l10n.yes : l10n.no),
                if (vm.vcpus != null) _Row(l10n.vcpus, '${vm.vcpus}'),
                if (vm.memoryBytes != null) _Row(l10n.memory, formatMemory(vm.memoryBytes!)),
                _Row(l10n.uuid, vm.uuid),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Forcing off is pulling the plug, so it takes a second, deliberate step.
class _ForceStopDialog extends StatefulWidget {
  const _ForceStopDialog({required this.name});

  final String name;

  @override
  State<_ForceStopDialog> createState() => _ForceStopDialogState();
}

class _ForceStopDialogState extends State<_ForceStopDialog> {
  var _understood = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.warning_amber, color: colors.error),
      title: Text(l10n.forceTitle(widget.name)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.forceBody),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _understood,
            onChanged: (value) => setState(() => _understood = value ?? false),
            title: Text(l10n.forceUnderstood),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: _understood ? () => Navigator.pop(context, true) : null,
          child: Text(l10n.force),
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
