import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/preferences.dart';
import '../core/screen.dart';
import '../l10n/l10n.dart';
import 'format.dart';
import 'ui.dart';

String styleName(AppLocalizations l10n, AppStyle style) => switch (style) {
  AppStyle.classic => l10n.styleClassic,
  AppStyle.expressive => l10n.styleExpressive,
  AppStyle.glass => l10n.styleGlass,
  AppStyle.terminal => l10n.styleTerminal,
  AppStyle.brutal => l10n.styleBrutal,
  AppStyle.minimal => l10n.styleMinimal,
};

String styleHint(AppLocalizations l10n, AppStyle style) => switch (style) {
  AppStyle.classic => l10n.styleClassicHint,
  AppStyle.expressive => l10n.styleExpressiveHint,
  AppStyle.glass => l10n.styleGlassHint,
  AppStyle.terminal => l10n.styleTerminalHint,
  AppStyle.brutal => l10n.styleBrutalHint,
  AppStyle.minimal => l10n.styleMinimalHint,
};

String colorName(AppLocalizations l10n, AppColor color) => switch (color) {
  AppColor.system => l10n.colorSystem,
  AppColor.midnight => l10n.colorMidnight,
  AppColor.graphite => l10n.colorGraphite,
  AppColor.aurora => l10n.colorAurora,
  AppColor.forest => l10n.colorForest,
  AppColor.ocean => l10n.colorOcean,
};

/// "0,5 s", "2 s (padrão)", "30 s".
String refreshLabel(AppLocalizations l10n, int ms) {
  final seconds = ms % 1000 == 0 ? '${ms ~/ 1000}' : formatDecimal(ms / 1000, 1);
  return ms == defaultRefreshMs ? l10n.refreshDefault(seconds) : l10n.refreshSeconds(seconds);
}

/// A made-up minute of CPU use, for the previews.
final _sample = [for (var i = 0; i < 40; i++) 38 + 22 * math.sin(i / 4) + 9 * math.sin(i * 1.7)];

/// Style, colour, light or dark, density, navigation and haptics. Every choice
/// applies at once.
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = Palette.of(context);
    final d = Design.of(context);
    final prefs = ref.watch(preferencesProvider).value ?? const Preferences();
    final accent = ref.watch(systemAccentProvider).value;
    final notifier = ref.read(preferencesProvider.notifier);
    void choose(Future<void> Function() change) {
      d.tick();
      change();
    }

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Text(d.headingText(title), style: d.heading(p).copyWith(fontSize: 13)),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.appearance)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          const _Preview(),
          section(l10n.styleTitle),
          SizedBox(
            height: 212,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: AppStyle.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final style = AppStyle.values[index];
                return _StyleTile(
                  style: style,
                  theme: themeFor(prefs.copyWith(style: style), p.brightness, accent),
                  selected: style == prefs.style,
                  onTap: () => choose(() => notifier.setStyle(style)),
                );
              },
            ),
          ),
          section(l10n.colorTitle),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              for (final color in AppColor.values)
                _Swatch(
                  color: color == AppColor.system ? accent : seedColors[color],
                  name: colorName(l10n, color),
                  wallpaper: color == AppColor.system,
                  selected: color == prefs.color,
                  onTap: color == AppColor.system && accent == null
                      ? null
                      : () => choose(() => notifier.setColor(color)),
                ),
            ],
          ),
          if (accent == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(l10n.colorSystemHint, style: TextStyle(color: p.muted, fontSize: 12)),
            ),
          section(l10n.modeTitle),
          SegmentedButton<AppMode>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: AppMode.system, label: Text(l10n.modeSystem)),
              ButtonSegment(value: AppMode.light, label: Text(l10n.modeLight)),
              ButtonSegment(value: AppMode.dark, label: Text(l10n.modeDark)),
            ],
            selected: {prefs.mode},
            onSelectionChanged: (chosen) => choose(() => notifier.setMode(chosen.single)),
          ),
          section(l10n.densityTitle),
          SegmentedButton<AppDensity>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: AppDensity.comfortable, label: Text(l10n.densityComfortable)),
              ButtonSegment(value: AppDensity.compact, label: Text(l10n.densityCompact)),
            ],
            selected: {prefs.density},
            onSelectionChanged: (chosen) => choose(() => notifier.setDensity(chosen.single)),
          ),
          const SizedBox(height: 20),
          StyledCard(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.space_bar),
                  title: Text(l10n.floatingNav),
                  subtitle: Text(l10n.floatingNavHint),
                  value: prefs.navFloats,
                  onChanged: (on) => choose(() => notifier.setFloatingNav(on)),
                ),
                const Divider(indent: 16, endIndent: 16),
                SwitchListTile(
                  secondary: const Icon(Icons.vibration),
                  title: Text(l10n.haptics),
                  subtitle: Text(l10n.hapticsHint),
                  value: prefs.haptics,
                  onChanged: (on) => choose(() => notifier.setHaptics(on)),
                ),
              ],
            ),
          ),
          section(l10n.refreshTitle),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final ms in refreshIntervals)
                ChoiceChip(
                  label: Text(refreshLabel(l10n, ms)),
                  selected: ms == prefs.refreshMs,
                  showCheckmark: false,
                  onSelected: (_) => choose(() => notifier.setRefresh(ms)),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text(l10n.refreshHint, style: TextStyle(color: p.muted, fontSize: 12)),
          ),
          section(l10n.dashboardTitle),
          StyledCard(
            // Both boards: the dashboard and the full-screen one.
            onTap: () => choose(() async {
              await notifier.resetDashboard();
              await notifier.resetFullBoard();
            }),
            child: ListTile(leading: const Icon(Icons.restart_alt), title: Text(l10n.resetLayout)),
          ),
        ],
      ),
    );
  }
}

/// A slice of the dashboard in the current look.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    return SizedBox(
      height: 150,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Panel(
              title: l10n.cpu,
              icon: Icons.memory,
              expand: true,
              child: Gauge(fraction: 0.62, label: '62 %', color: p.accent, figureSize: 20),
            ),
          ),
          SizedBox(width: Design.of(context).gap),
          Expanded(
            child: Panel(
              title: l10n.network,
              icon: Icons.swap_vert,
              expand: true,
              trailing: Tooltip(message: l10n.live, child: StatusDot(p.green)),
              child: Sparkline(
                lines: [
                  (_sample, p.accent2),
                  ([for (final value in _sample) value * 0.45 + 6], p.accent3),
                ],
                capacity: _sample.length,
                max: 100,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One style, drawn in itself, with its name and what makes it different.
class _StyleTile extends StatelessWidget {
  const _StyleTile({
    required this.style,
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final AppStyle style;
  final ThemeData theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    return Semantics(
      selected: selected,
      button: true,
      label: styleName(l10n, style),
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 156,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 142,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: selected ? p.accent : p.border,
                    width: selected ? 2.5 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Theme(
                    data: theme,
                    child: Builder(builder: (context) => const AppBackdrop(child: _Miniature())),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      styleName(l10n, style),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (selected) Icon(Icons.check_circle, size: 18, color: p.accent),
                ],
              ),
              Expanded(
                child: Text(
                  styleHint(l10n, style),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: p.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Miniature extends StatelessWidget {
  const _Miniature();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return DefaultTextStyle(
      style: TextStyle(color: p.text, fontFamily: Design.of(context).fontFamily),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Panel(
          title: 'CPU',
          padding: const EdgeInsets.all(10),
          expand: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Gauge(fraction: 0.62, label: '62%', color: p.accent, figureSize: 16),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 18,
                child: Sparkline(lines: [(_sample, p.accent)], capacity: _sample.length, max: 100),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.name,
    required this.wallpaper,
    required this.selected,
    required this.onTap,
  });

  final Color? color;
  final String name;
  final bool wallpaper;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final shown = color ?? p.surfaceHigh;
    return Semantics(
      selected: selected,
      button: true,
      enabled: onTap != null,
      label: name,
      child: GestureDetector(
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.45 : 1,
          child: SizedBox(
            width: 70,
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 52,
                  height: 52,
                  padding: EdgeInsets.all(selected ? 4 : 0),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? p.text : Colors.transparent, width: 2),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: shown,
                      border: Border.all(color: p.text.withValues(alpha: 0.12)),
                    ),
                    child: wallpaper
                        ? Icon(
                            Icons.wallpaper,
                            size: 20,
                            color: Colors.white.withValues(alpha: 0.9),
                          )
                        : selected
                        ? const Icon(Icons.check, size: 20, color: Colors.white)
                        : null,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: selected ? p.text : p.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
