import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/screen.dart';
import '../l10n/l10n.dart';
import 'format.dart';
import 'ui.dart';

/// What a full screen shows: each of the server's tabs has its own.
enum FullView { dashboard, resources, docker, vms }

/// The full screen for the tab at [index], as the server screen orders them.
FullView fullViewForTab(int index) =>
    index >= 0 && index < FullView.values.length ? FullView.values[index] : FullView.dashboard;

/// A full screen's frame: the screen turned sideways, kept on and free of the
/// system bars, with a heading and a clock.
///
/// Opened with the button it turns the screen sideways; opened by turning the
/// phone it closes when the phone is turned upright again.
class FullScreenFrame extends StatefulWidget {
  const FullScreenFrame({
    required this.header,
    required this.body,
    this.openedByRotation = false,
    super.key,
  });

  /// Rebuilt every few seconds with the time, and given how to close.
  final Widget Function(BuildContext context, DateTime now, VoidCallback close) header;
  final Widget body;
  final bool openedByRotation;

  @override
  State<FullScreenFrame> createState() => _FullScreenFrameState();
}

class _FullScreenFrameState extends State<FullScreenFrame> {
  Timer? _clock;
  var _now = DateTime.now();
  var _leaving = false;

  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    if (!widget.openedByRotation) {
      unawaited(
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    }
    unawaited(ScreenAwake.keepOn(true));
    _clock = Timer.periodic(const Duration(seconds: 10), (_) {
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    unawaited(ScreenAwake.keepOn(false));
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _close() {
    if (_leaving) return;
    _leaving = true;
    if (context.canPop()) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.openedByRotation && MediaQuery.orientationOf(context) == Orientation.portrait) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _close();
      });
    }
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              widget.header(context, _now, _close),
              const SizedBox(height: 10),
              Expanded(child: widget.body),
            ],
          ),
        ),
      ),
    );
  }
}

/// The heading of a full screen: whether it is live, the server, a line of
/// details, the clock and the way out.
class FullScreenHeader extends StatelessWidget {
  const FullScreenHeader({
    required this.title,
    required this.now,
    required this.onClose,
    this.details = '',
    this.connected = true,
    this.icon,
    this.actions = const [],
    this.showClock = true,
    super.key,
  });

  final String title;
  final String details;
  final DateTime now;
  final VoidCallback onClose;
  final bool connected;

  /// The view's own, before the title.
  final IconData? icon;

  /// Before the way out.
  final List<Widget> actions;
  final bool showClock;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    return Row(
      children: [
        StatusDot(connected ? p.green : p.amber, size: 12),
        const SizedBox(width: 12),
        if (icon != null) ...[Icon(icon, size: 22, color: p.accent), const SizedBox(width: 8)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: p.text),
              ),
              if (details.isNotEmpty)
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.muted),
                ),
            ],
          ),
        ),
        if (showClock)
          // Shrinks before the row would overflow on a narrow screen.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                children: [
                  Pill(connected ? l10n.live : l10n.offline, color: connected ? p.green : p.amber),
                  const SizedBox(width: 14),
                  Text(
                    formatClock(now),
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                      color: p.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ...actions,
        IconButton(
          tooltip: l10n.closeFullDashboard,
          onPressed: onClose,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.fullscreen_exit),
        ),
      ],
    );
  }
}

/// A panel that fills its share of a full screen; what does not fit scrolls
/// inside it, so nothing is ever cut off.
class FullPanel extends StatelessWidget {
  const FullPanel({
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
    this.scroll = true,
    super.key,
  });

  final String title;
  final IconData icon;
  final Widget? trailing;
  final Widget child;

  /// False when the child lays itself out in the height it gets.
  final bool scroll;

  @override
  Widget build(BuildContext context) => Panel(
    title: title,
    icon: icon,
    trailing: trailing,
    padding: const EdgeInsets.all(12),
    expand: true,
    child: scroll ? SingleChildScrollView(child: child) : child,
  );
}
