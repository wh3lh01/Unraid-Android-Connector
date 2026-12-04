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

/// The full screens side by side, one per tab in the tabs' order: a swipe goes
/// to the next, the dots in the heading go straight to one.
///
/// While it is open the screen is turned sideways, kept on and free of the
/// system bars. Opened with the button it turns the screen sideways; opened by
/// turning the phone it closes when the phone is turned upright again. Closing
/// it gives back the index of the page last shown.
class FullScreenPager extends StatefulWidget {
  const FullScreenPager({
    required this.initial,
    required this.page,
    this.openedByRotation = false,
    super.key,
  });

  final FullView initial;
  final Widget Function(FullView view) page;
  final bool openedByRotation;

  @override
  State<FullScreenPager> createState() => _FullScreenPagerState();
}

class _FullScreenPagerState extends State<FullScreenPager> {
  late final _controller = PageController(initialPage: widget.initial.index);
  late var _page = widget.initial.index;
  var _locked = false;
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
  }

  @override
  void dispose() {
    _controller.dispose();
    unawaited(ScreenAwake.keepOn(false));
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _close() {
    if (_leaving) return;
    _leaving = true;
    if (context.canPop()) context.pop(_page);
  }

  void _goTo(int page) {
    if (_locked || page == _page) return;
    unawaited(
      _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _lock(bool locked) {
    if (locked != _locked) setState(() => _locked = locked);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.openedByRotation && MediaQuery.orientationOf(context) == Orientation.portrait) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _close();
      });
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: FullScreenScope(
        page: _page,
        pages: FullView.values.length,
        locked: _locked,
        onPage: _goTo,
        onClose: _close,
        onLock: _lock,
        child: PageView(
          controller: _controller,
          physics: _locked ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
          onPageChanged: (page) => setState(() => _page = page),
          children: [for (final view in FullView.values) widget.page(view)],
        ),
      ),
    );
  }
}

/// What the pages of a [FullScreenPager] share: which one shows, how to go to
/// another, how to close, and how to hold the swipe while one is being edited.
class FullScreenScope extends InheritedWidget {
  const FullScreenScope({
    required this.page,
    required this.pages,
    required this.locked,
    required this.onPage,
    required this.onClose,
    required this.onLock,
    required super.child,
    super.key,
  });

  final int page;
  final int pages;
  final bool locked;
  final ValueChanged<int> onPage;
  final VoidCallback onClose;
  final ValueChanged<bool> onLock;

  static FullScreenScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FullScreenScope>();

  @override
  bool updateShouldNotify(FullScreenScope old) =>
      page != old.page || pages != old.pages || locked != old.locked;
}

/// A full screen's page: a heading with a clock over the body.
class FullScreenFrame extends StatefulWidget {
  const FullScreenFrame({required this.header, required this.body, super.key});

  /// Rebuilt every few seconds with the time, and given how to close.
  final Widget Function(BuildContext context, DateTime now, VoidCallback close) header;
  final Widget body;

  @override
  State<FullScreenFrame> createState() => _FullScreenFrameState();
}

class _FullScreenFrameState extends State<FullScreenFrame> {
  Timer? _clock;
  var _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 10), (_) {
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _close() {
    final scope = context.getInheritedWidgetOfExactType<FullScreenScope>();
    if (scope != null) {
      scope.onClose();
    } else if (context.canPop()) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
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
          // Held to the right; shrinks before the row would overflow on a
          // narrow screen.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _PageDots(),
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
                  const SizedBox(width: 6),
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

/// A dot per full screen, the one shown filled; a tap goes to that one.
class _PageDots extends StatelessWidget {
  const _PageDots();

  @override
  Widget build(BuildContext context) {
    final scope = FullScreenScope.maybeOf(context);
    if (scope == null || scope.pages < 2 || scope.locked) return const SizedBox.shrink();
    final p = Palette.of(context);
    final l10n = context.l10n;
    final names = [l10n.tabDashboard, l10n.tabResources, l10n.tabDocker, l10n.tabVms];
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var page = 0; page < scope.pages; page++)
            Tooltip(
              message: page < names.length ? names[page] : '${page + 1}',
              child: InkResponse(
                onTap: () => scope.onPage(page),
                radius: 14,
                child: SizedBox.square(
                  dimension: 22,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: page == scope.page ? 16 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: page == scope.page ? p.accent : p.muted.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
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
