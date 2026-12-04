/// The app's look: six design languages (shapes, type, gauges, charts and
/// navigation, not just colours) and the pieces the screens share.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/preferences.dart';

export '../core/preferences.dart' show AppColor, AppDensity, AppMode, AppStyle;

const _darkGreen = Color(0xFF34D399);
const _darkAmber = Color(0xFFF5A524);
const _darkRed = Color(0xFFFF5C7A);
const _lightGreen = Color(0xFF059669);
const _lightAmber = Color(0xFFD97706);
const _lightRed = Color(0xFFE11D48);

/// The colour each choice starts from; [AppColor.system] uses the wallpaper's.
const seedColors = {
  AppColor.midnight: Color(0xFF4F8CFF),
  AppColor.graphite: Color(0xFFFF8C2F),
  AppColor.aurora: Color(0xFFA855F7),
  AppColor.forest: Color(0xFF2DD4BF),
  AppColor.ocean: Color(0xFF38BDF8),
};

Color _tone(Color color, {double? lightness, double? saturation, double hue = 0}) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withHue((hsl.hue + hue) % 360)
      .withLightness(lightness ?? hsl.lightness)
      .withSaturation(saturation ?? hsl.saturation)
      .toColor();
}

Color _over(Color color, double alpha, Color base) =>
    Color.alphaBlend(color.withValues(alpha: alpha), base);

/// One theme's colours, including those Material has no slot for. Widgets read
/// it with [Palette.of], so a new theme repaints everything.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.text,
    required this.muted,
    required this.accent,
    required this.accent2,
    required this.accent3,
    this.onAccent = Colors.white,
    this.green = _darkGreen,
    this.amber = _darkAmber,
    this.red = _darkRed,
  });

  /// Material's tonal roles, with status colours that read on them.
  factory Palette.fromScheme(ColorScheme s) {
    final dark = s.brightness == Brightness.dark;
    return Palette(
      brightness: s.brightness,
      background: s.surface,
      surface: s.surfaceContainer,
      surfaceHigh: s.surfaceContainerHighest,
      border: s.outlineVariant,
      text: s.onSurface,
      muted: s.onSurfaceVariant,
      accent: s.primary,
      onAccent: s.onPrimary,
      accent2: s.tertiary,
      accent3: s.secondary,
      green: dark ? _darkGreen : _lightGreen,
      amber: dark ? _darkAmber : _lightAmber,
      red: dark ? _darkRed : _lightRed,
    );
  }

  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color border;
  final Color text;
  final Color muted;

  /// The main colour: CPU, buttons, selection.
  final Color accent;

  /// Traffic received.
  final Color accent2;

  /// Memory and traffic sent.
  final Color accent3;
  final Color onAccent;

  /// Running, healthy, cool.
  final Color green;

  /// Paused, warm, busy.
  final Color amber;

  /// Failing, hot, full.
  final Color red;

  bool get isDark => brightness == Brightness.dark;

  static Palette of(BuildContext context) => Theme.of(context).extension<Palette>()!;

  /// The original dashboard colours, tuned by hand.
  static const _classicDark = {
    AppColor.midnight: Palette(
      brightness: Brightness.dark,
      background: Color(0xFF0A0F1E),
      surface: Color(0xFF121A2E),
      surfaceHigh: Color(0xFF1A2440),
      border: Color(0xFF222C4A),
      text: Color(0xFFE7EBF6),
      muted: Color(0xFF8792B0),
      accent: Color(0xFF4F8CFF),
      accent2: Color(0xFF22D3EE),
      accent3: Color(0xFFA78BFA),
    ),
    // Close to the Unraid WebUI: neutral greys and its orange.
    AppColor.graphite: Palette(
      brightness: Brightness.dark,
      background: Color(0xFF111214),
      surface: Color(0xFF1B1C1F),
      surfaceHigh: Color(0xFF26282C),
      border: Color(0xFF2E3035),
      text: Color(0xFFEDEDED),
      muted: Color(0xFF9A9DA3),
      accent: Color(0xFFFF8C2F),
      accent2: Color(0xFF3FC1C9),
      accent3: Color(0xFFF2C14E),
      onAccent: Color(0xFF1B1C1F),
    ),
    AppColor.aurora: Palette(
      brightness: Brightness.dark,
      background: Color(0xFF0D0A1A),
      surface: Color(0xFF17122B),
      surfaceHigh: Color(0xFF221A3D),
      border: Color(0xFF2E2552),
      text: Color(0xFFEFEAFF),
      muted: Color(0xFF9B91C2),
      accent: Color(0xFFA855F7),
      accent2: Color(0xFF22D3EE),
      accent3: Color(0xFFF472B6),
    ),
    AppColor.forest: Palette(
      brightness: Brightness.dark,
      background: Color(0xFF07130E),
      surface: Color(0xFF0F1F18),
      surfaceHigh: Color(0xFF162B22),
      border: Color(0xFF1E3A2D),
      text: Color(0xFFE4F2EA),
      muted: Color(0xFF85A495),
      accent: Color(0xFF2DD4BF),
      accent2: Color(0xFFA3E635),
      accent3: Color(0xFFFBBF24),
      onAccent: Color(0xFF07130E),
      green: Color(0xFF4ADE80),
    ),
    AppColor.ocean: Palette(
      brightness: Brightness.dark,
      background: Color(0xFF041420),
      surface: Color(0xFF0A2131),
      surfaceHigh: Color(0xFF0F2D42),
      border: Color(0xFF16384F),
      text: Color(0xFFE2F1FA),
      muted: Color(0xFF7FA3B8),
      accent: Color(0xFF38BDF8),
      accent2: Color(0xFF5EEAD4),
      accent3: Color(0xFF818CF8),
      onAccent: Color(0xFF041420),
    ),
  };

  /// The colours of [style] in [color], light or dark. [systemAccent] is the
  /// wallpaper's colour, when the phone has one.
  static Palette resolve(
    AppStyle style,
    AppColor color,
    Brightness brightness, {
    Color? systemAccent,
  }) {
    final dark = brightness == Brightness.dark;
    final seed = color == AppColor.system
        ? systemAccent ?? seedColors[AppColor.midnight]!
        : seedColors[color]!;
    ColorScheme scheme([DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot]) =>
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          dynamicSchemeVariant: variant,
        );
    switch (style) {
      case AppStyle.classic:
        final named = _classicDark[color];
        if (dark && named != null) return named;
        final s = scheme(DynamicSchemeVariant.fidelity);
        if (dark) {
          return Palette.fromScheme(s).copyWith(
            background: _over(s.primary, 0.04, const Color(0xFF0A0D16)),
            surface: _over(s.primary, 0.07, const Color(0xFF111522)),
            surfaceHigh: _over(s.primary, 0.12, const Color(0xFF171C2C)),
          );
        }
        final hues = named ?? _classicDark[AppColor.midnight]!;
        return Palette(
          brightness: Brightness.light,
          background: const Color(0xFFF2F4F9),
          surface: Colors.white,
          surfaceHigh: const Color(0xFFE9EDF5),
          border: const Color(0xFFDCE1EB),
          text: const Color(0xFF111827),
          muted: const Color(0xFF6B7280),
          accent: s.primary,
          onAccent: s.onPrimary,
          accent2: _tone(hues.accent2, lightness: 0.38),
          accent3: _tone(hues.accent3, lightness: 0.45),
          green: _lightGreen,
          amber: _lightAmber,
          red: _lightRed,
        );
      case AppStyle.expressive:
        return Palette.fromScheme(scheme(DynamicSchemeVariant.vibrant));
      case AppStyle.glass:
        final s = scheme(DynamicSchemeVariant.tonalSpot);
        return Palette.fromScheme(s).copyWith(
          background: dark
              ? _over(s.primary, 0.08, const Color(0xFF05070D))
              : _over(s.primary, 0.06, const Color(0xFFF4F6FB)),
          accent2: _tone(s.primary, hue: 50, lightness: dark ? 0.68 : 0.42, saturation: 0.75),
          accent3: _tone(s.primary, hue: -60, lightness: dark ? 0.72 : 0.45, saturation: 0.7),
        );
      case AppStyle.terminal:
        if (dark) {
          final phosphor = _tone(seed, lightness: 0.62, saturation: 0.85);
          const background = Color(0xFF040705);
          return Palette(
            brightness: Brightness.dark,
            background: background,
            surface: const Color(0xFF090D0A),
            surfaceHigh: const Color(0xFF111712),
            border: _over(phosphor, 0.3, background),
            text: _tone(phosphor, lightness: 0.85),
            muted: _over(phosphor, 0.62, background),
            accent: phosphor,
            onAccent: background,
            accent2: _tone(phosphor, hue: 45),
            accent3: _tone(phosphor, hue: -45),
            green: const Color(0xFF4AF626),
            amber: const Color(0xFFFFB000),
            red: const Color(0xFFFF3B3B),
          );
        }
        const paper = Color(0xFFF3EFE4);
        const ink = Color(0xFF1D1B16);
        final accent = _tone(seed, lightness: 0.36, saturation: 0.8);
        return Palette(
          brightness: Brightness.light,
          background: paper,
          surface: const Color(0xFFFBF8F0),
          surfaceHigh: const Color(0xFFE9E4D6),
          border: _over(ink, 0.28, paper),
          text: ink,
          muted: const Color(0xFF6B6558),
          accent: accent,
          accent2: _tone(accent, hue: 45),
          accent3: _tone(accent, hue: -45),
          green: const Color(0xFF237A16),
          amber: const Color(0xFF9A5B00),
          red: const Color(0xFFB3261E),
        );
      case AppStyle.brutal:
        final accent = _tone(seed, lightness: dark ? 0.62 : 0.55, saturation: 0.95);
        final ink = dark ? const Color(0xFFF7F7F2) : const Color(0xFF111111);
        return Palette(
          brightness: brightness,
          background: dark ? const Color(0xFF141414) : const Color(0xFFFFF4DF),
          surface: dark ? const Color(0xFF1F1F1F) : Colors.white,
          surfaceHigh: dark ? const Color(0xFF2A2A2A) : const Color(0xFFFFE8B8),
          border: ink,
          text: ink,
          muted: dark ? const Color(0xFFBDBDB5) : const Color(0xFF4A4A4A),
          accent: accent,
          onAccent: const Color(0xFF111111),
          accent2: _tone(accent, hue: 150, lightness: dark ? 0.6 : 0.5),
          accent3: _tone(accent, hue: -110, lightness: dark ? 0.68 : 0.6),
          green: dark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A),
          amber: dark ? const Color(0xFFFACC15) : const Color(0xFFEAB308),
          red: dark ? const Color(0xFFFF5C5C) : const Color(0xFFEF4444),
        );
      case AppStyle.minimal:
        final s = scheme(DynamicSchemeVariant.fidelity);
        return Palette(
          brightness: brightness,
          background: dark ? Colors.black : Colors.white,
          surface: dark ? const Color(0xFF0E0E10) : const Color(0xFFF6F6F7),
          surfaceHigh: dark ? const Color(0xFF18181B) : const Color(0xFFEDEDEF),
          border: dark ? const Color(0xFF26262A) : const Color(0xFFE4E4E7),
          text: dark ? const Color(0xFFFAFAFA) : const Color(0xFF09090B),
          muted: dark ? const Color(0xFF8B8B93) : const Color(0xFF71717A),
          accent: s.primary,
          onAccent: s.onPrimary,
          accent2: dark ? const Color(0xFFD4D4D8) : const Color(0xFF3F3F46),
          accent3: _tone(s.primary, hue: 30, lightness: dark ? 0.7 : 0.45),
          green: dark ? _darkGreen : _lightGreen,
          amber: dark ? _darkAmber : _lightAmber,
          red: dark ? _darkRed : _lightRed,
        );
    }
  }

  @override
  Palette copyWith({
    Color? background,
    Color? surface,
    Color? surfaceHigh,
    Color? accent2,
    Color? accent3,
  }) => Palette(
    brightness: brightness,
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceHigh: surfaceHigh ?? this.surfaceHigh,
    border: border,
    text: text,
    muted: muted,
    accent: accent,
    accent2: accent2 ?? this.accent2,
    accent3: accent3 ?? this.accent3,
    onAccent: onAccent,
    green: green,
    amber: amber,
    red: red,
  );

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 || other == null ? this : other;

  /// Busy or full: [base], then amber from 75 % and red from 90 %.
  Color level(double fraction, {Color? base}) => fraction >= 0.9
      ? red
      : fraction >= 0.75
      ? amber
      : base ?? accent;
}

enum GaugeKind { ring, wavy, glow, ascii, block, line }

/// How the chosen style draws things: shapes, type, gauges and charts.
@immutable
class Design extends ThemeExtension<Design> {
  const Design({
    this.style = AppStyle.classic,
    this.compact = false,
    this.haptics = true,
    this.floatingNav = false,
  });

  final AppStyle style;
  final bool compact;
  final bool haptics;
  final bool floatingNav;

  static Design of(BuildContext context) => Theme.of(context).extension<Design>() ?? const Design();

  /// Between cards.
  double get gap => compact ? 8 : 12;

  EdgeInsets get panelPadding => switch (style) {
    AppStyle.minimal => EdgeInsets.fromLTRB(2, compact ? 10 : 14, 2, compact ? 10 : 14),
    AppStyle.expressive => EdgeInsets.all(compact ? 14 : 20),
    _ => EdgeInsets.all(compact ? 12 : 16),
  };

  double get radius => switch (style) {
    AppStyle.classic => 20,
    AppStyle.expressive => 28,
    AppStyle.glass => 26,
    AppStyle.terminal => 0,
    AppStyle.brutal => 6,
    AppStyle.minimal => 0,
  };

  /// Buttons and chips.
  double get controlRadius => switch (style) {
    AppStyle.classic => 14,
    AppStyle.expressive || AppStyle.glass => 99,
    AppStyle.terminal => 0,
    AppStyle.brutal => 6,
    AppStyle.minimal => 8,
  };

  GaugeKind get gauge => switch (style) {
    AppStyle.classic => GaugeKind.ring,
    AppStyle.expressive => GaugeKind.wavy,
    AppStyle.glass => GaugeKind.glow,
    AppStyle.terminal => GaugeKind.ascii,
    AppStyle.brutal => GaugeKind.block,
    AppStyle.minimal => GaugeKind.line,
  };

  bool get roundGauge =>
      gauge == GaugeKind.ring || gauge == GaugeKind.wavy || gauge == GaugeKind.glow;

  String? get fontFamily => style == AppStyle.terminal ? 'monospace' : null;

  static const monoFallback = ['Menlo', 'Consolas', 'Courier New', 'Courier'];

  bool get squareDots => style == AppStyle.terminal || style == AppStyle.brutal;

  /// A big figure, such as a percentage.
  TextStyle figure(Palette p, double size) => switch (style) {
    AppStyle.classic => TextStyle(fontSize: size, fontWeight: FontWeight.w700),
    AppStyle.expressive => TextStyle(
      fontSize: size * 1.08,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.8,
    ),
    AppStyle.glass => TextStyle(fontSize: size, fontWeight: FontWeight.w600, letterSpacing: -0.4),
    AppStyle.terminal => TextStyle(
      fontSize: size * 0.9,
      fontWeight: FontWeight.w700,
      color: p.accent,
      fontFamily: 'monospace',
      fontFamilyFallback: monoFallback,
    ),
    AppStyle.brutal => TextStyle(fontSize: size * 1.1, fontWeight: FontWeight.w900),
    AppStyle.minimal => TextStyle(
      fontSize: size * 1.25,
      fontWeight: FontWeight.w200,
      letterSpacing: -1,
    ),
  }.copyWith(fontFeatures: tabular, color: style == AppStyle.terminal ? p.accent : p.text);

  /// A card's heading.
  TextStyle heading(Palette p) => switch (style) {
    AppStyle.classic => TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.3,
      color: p.muted,
    ),
    AppStyle.expressive => TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.accent),
    AppStyle.glass => TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.text),
    AppStyle.terminal => TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.8,
      color: p.accent,
    ),
    AppStyle.brutal => TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w900,
      letterSpacing: 1.2,
      color: p.text,
    ),
    AppStyle.minimal => TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.6,
      color: p.muted,
    ),
  };

  String headingText(String title) => switch (style) {
    AppStyle.terminal => '> ${title.toUpperCase()}',
    AppStyle.brutal || AppStyle.minimal => title.toUpperCase(),
    _ => title,
  };

  /// A light tick under the finger, when the person wants it.
  void tick() {
    if (haptics) HapticFeedback.selectionClick();
  }

  @override
  Design copyWith() => this;

  @override
  Design lerp(Design? other, double t) => t < 0.5 || other == null ? this : other;
}

const tabular = [FontFeature.tabularFigures()];

final _themes = <String, ThemeData>{};

/// [buildTheme], kept: the app and the style previews ask for the same ones.
ThemeData themeFor(Preferences prefs, Brightness brightness, Color? accent) => _themes.putIfAbsent(
  [
    prefs.style,
    prefs.color,
    prefs.density,
    prefs.haptics,
    prefs.navFloats,
    brightness,
    accent?.toARGB32(),
  ].join('/'),
  () => buildTheme(prefs, brightness, systemAccent: accent),
);

/// The whole look for these preferences.
ThemeData buildTheme(Preferences prefs, Brightness brightness, {Color? systemAccent}) {
  final p = Palette.resolve(prefs.style, prefs.color, brightness, systemAccent: systemAccent);
  final d = Design(
    style: prefs.style,
    compact: prefs.density == AppDensity.compact,
    haptics: prefs.haptics,
    floatingNav: prefs.navFloats,
  );
  final style = prefs.style;
  final squared = style == AppStyle.terminal || style == AppStyle.brutal;
  final ink = style == AppStyle.brutal ? BorderSide(color: p.text, width: 2) : BorderSide.none;
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(d.controlRadius),
    side: ink,
  );
  final scheme = ColorScheme.fromSeed(seedColor: p.accent, brightness: brightness).copyWith(
    primary: p.accent,
    onPrimary: p.onAccent,
    primaryContainer: _over(p.accent, 0.25, p.surface),
    onPrimaryContainer: p.text,
    secondary: p.accent2,
    secondaryContainer: _over(p.accent, 0.2, p.surface),
    onSecondaryContainer: p.text,
    tertiary: p.amber,
    error: p.red,
    onError: Colors.white,
    errorContainer: _over(p.red, 0.25, p.surface),
    onErrorContainer: p.text,
    surface: p.background,
    onSurface: p.text,
    onSurfaceVariant: p.muted,
    surfaceContainerLowest: p.background,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.surfaceHigh,
    surfaceContainerHighest: p.surfaceHigh,
    outline: p.muted,
    outlineVariant: p.border,
  );
  final base = ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: d.fontFamily,
    fontFamilyFallback: style == AppStyle.terminal ? Design.monoFallback : null,
    visualDensity: d.compact ? VisualDensity.compact : VisualDensity.standard,
  );
  final title = switch (style) {
    AppStyle.classic => const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
    AppStyle.expressive => const TextStyle(
      fontSize: 28,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
    ),
    AppStyle.glass => const TextStyle(
      fontSize: 30,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
    ),
    AppStyle.terminal => TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.accent),
    AppStyle.brutal => const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
    AppStyle.minimal => const TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w300,
      letterSpacing: -0.3,
    ),
  };
  final largeTitle = style == AppStyle.expressive || style == AppStyle.glass;
  return base.copyWith(
    extensions: [p, d],
    // Each page paints its own backdrop; see [AppBackdrop].
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: p.background,
    textTheme: base.textTheme.apply(bodyColor: p.text, displayColor: p.text),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _BackdropTransitions(),
        TargetPlatform.iOS: _BackdropTransitions(),
        TargetPlatform.macOS: _BackdropTransitions(),
        TargetPlatform.windows: _BackdropTransitions(),
        TargetPlatform.linux: _BackdropTransitions(),
        TargetPlatform.fuchsia: _BackdropTransitions(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: largeTitle ? 68 : null,
      // Merged into the theme's own, so it keeps its font and metrics.
      titleTextStyle: base.textTheme.titleLarge!
          .merge(title)
          .copyWith(
            color: title.color ?? p.text,
            fontFamily: d.fontFamily,
            fontFamilyFallback: style == AppStyle.terminal ? Design.monoFallback : null,
          ),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(d.radius),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    listTileTheme: ListTileThemeData(iconColor: p.muted),
    dividerTheme: DividerThemeData(color: p.border, space: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: switch (style) {
        AppStyle.glass => p.surface.withValues(alpha: 0.7),
        AppStyle.minimal || AppStyle.terminal => p.background,
        _ => p.surface,
      },
      surfaceTintColor: Colors.transparent,
      indicatorColor: switch (style) {
        AppStyle.minimal => Colors.transparent,
        AppStyle.brutal => p.accent,
        _ => p.accent.withValues(alpha: 0.2),
      },
      indicatorShape: squared
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(style == AppStyle.brutal ? 4 : 0),
              side: style == AppStyle.brutal ? ink : BorderSide(color: p.accent),
            )
          : null,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? (style == AppStyle.brutal ? p.onAccent : p.accent)
              : p.muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: style == AppStyle.brutal ? FontWeight.w900 : FontWeight.w600,
          color: states.contains(WidgetState.selected) ? p.text : p.muted,
        ),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.accent,
      linearTrackColor: p.border,
      linearMinHeight: 6,
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: style == AppStyle.brutal ? ink : BorderSide(color: p.border),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        side: style == AppStyle.brutal ? ink : BorderSide(color: p.border),
        selectedBackgroundColor: style == AppStyle.brutal
            ? p.accent
            : p.accent.withValues(alpha: 0.2),
        selectedForegroundColor: style == AppStyle.brutal ? p.onAccent : p.text,
        foregroundColor: p.muted,
        shape: squared
            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(d.controlRadius))
            : null,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? p.onAccent : p.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? p.accent : p.surfaceHigh,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.accent,
      foregroundColor: p.onAccent,
      elevation: style == AppStyle.minimal ? 0 : null,
      shape: switch (style) {
        AppStyle.expressive => const StadiumBorder(),
        AppStyle.glass => const StadiumBorder(),
        AppStyle.terminal => RoundedRectangleBorder(side: BorderSide(color: p.accent)),
        AppStyle.brutal => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: p.text, width: 2.5),
        ),
        AppStyle.minimal => RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        AppStyle.classic => RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      },
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(squared ? d.radius : 28),
        side: ink,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(squared ? d.radius : 16),
        side: ink,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.surfaceHigh,
      contentTextStyle: TextStyle(color: p.text, fontFamily: d.fontFamily),
      shape: shape,
    ),
    bannerTheme: MaterialBannerThemeData(backgroundColor: _over(p.amber, 0.18, p.background)),
  );
}

/// Paints the style's backdrop behind every page, so pages stay opaque while
/// they slide over each other.
///
/// Android gets the predictive back gesture (Android 14+); other platforms keep
/// their own transition, such as the iOS slide.
class _BackdropTransitions extends PageTransitionsBuilder {
  const _BackdropTransitions();

  static const _platform = PageTransitionsTheme();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final page = AppBackdrop(child: child);
    return Theme.of(context).platform == TargetPlatform.android
        ? const PredictiveBackPageTransitionsBuilder().buildTransitions(
            route,
            context,
            animation,
            secondaryAnimation,
            page,
          )
        : _platform.buildTransitions(route, context, animation, secondaryAnimation, page);
  }
}

/// The page's background: a soft colour field for glass, scan lines for the
/// terminal, a dot grid for brutal, plain otherwise.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final style = Design.of(context).style;
    return CustomPaint(painter: _BackdropPainter(p, style), child: child);
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.p, this.style);

  final Palette p;
  final AppStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = p.background);
    switch (style) {
      case AppStyle.glass:
        final strength = p.isDark ? 0.42 : 0.3;
        for (final (color, x, y, r) in [
          (p.accent, 0.1, 0.05, 0.75),
          (p.accent3, 0.95, 0.35, 0.7),
          (p.accent2, 0.25, 0.9, 0.8),
        ]) {
          final center = Offset(size.width * x, size.height * y);
          final radius = size.shortestSide * r;
          canvas.drawCircle(
            center,
            radius,
            Paint()
              ..shader = RadialGradient(
                colors: [
                  color.withValues(alpha: strength),
                  color.withValues(alpha: 0),
                ],
              ).createShader(Rect.fromCircle(center: center, radius: radius)),
          );
        }
      case AppStyle.terminal:
        final line = Paint()..color = p.accent.withValues(alpha: p.isDark ? 0.035 : 0.05);
        for (var y = 0.0; y < size.height; y += 3) {
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), line);
        }
      case AppStyle.brutal:
        final dot = Paint()..color = p.text.withValues(alpha: 0.12);
        for (var y = 12.0; y < size.height; y += 24) {
          for (var x = 12.0; x < size.width; x += 24) {
            canvas.drawCircle(Offset(x, y), 1.2, dot);
          }
        }
      case AppStyle.classic || AppStyle.expressive || AppStyle.minimal:
        break;
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.p != p || old.style != style;
}

/// A tile in the style's own material: a gradient card, a tonal block, frosted
/// glass, a framed terminal pane, a slab with a hard shadow or a ruled section.
class Surface extends StatelessWidget {
  const Surface({
    required this.child,
    this.radius,
    this.color,
    this.onTap,
    this.elevated = false,
    super.key,
  });

  final Widget child;
  final double? radius;

  /// Replaces the style's fill, as for a selected item.
  final Color? color;
  final VoidCallback? onTap;

  /// Floats above the page, as the navigation bar does.
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final r = BorderRadius.circular(radius ?? d.radius);
    Widget content = Material(
      type: MaterialType.transparency,
      child: onTap == null ? child : InkWell(onTap: onTap, child: child),
    );
    final shadow = elevated && d.style != AppStyle.brutal
        ? [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isDark ? 0.45 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ]
        : null;
    switch (d.style) {
      case AppStyle.glass:
        final light = Colors.white;
        return DecoratedBox(
          decoration: BoxDecoration(borderRadius: r, boxShadow: shadow),
          child: ClipRRect(
            borderRadius: r,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: r,
                  color: color,
                  border: Border.all(color: light.withValues(alpha: p.isDark ? 0.14 : 0.75)),
                  gradient: color != null
                      ? null
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: p.isDark
                              ? [light.withValues(alpha: 0.11), light.withValues(alpha: 0.03)]
                              : [light.withValues(alpha: 0.72), light.withValues(alpha: 0.42)],
                        ),
                ),
                child: content,
              ),
            ),
          ),
        );
      case AppStyle.brutal:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? p.surface,
            borderRadius: r,
            border: Border.all(color: p.text, width: 2.5),
            boxShadow: [BoxShadow(color: p.text, offset: const Offset(4, 4))],
          ),
          child: ClipRRect(borderRadius: r, child: content),
        );
      case AppStyle.minimal:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? (elevated ? p.surface : null),
            borderRadius: elevated ? r : null,
            boxShadow: shadow,
            border: elevated
                ? Border.all(color: p.border)
                : Border(top: BorderSide(color: p.border)),
          ),
          child: content,
        );
      case AppStyle.terminal:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? p.surface,
            border: Border.all(color: p.border),
            boxShadow: shadow,
          ),
          child: content,
        );
      case AppStyle.expressive:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? (elevated ? p.surfaceHigh : p.surface),
            borderRadius: r,
            boxShadow: shadow,
          ),
          child: ClipRRect(borderRadius: r, child: content),
        );
      case AppStyle.classic:
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: r,
            border: Border.all(color: p.border),
            boxShadow: shadow,
            color: color,
            gradient: color != null
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color.lerp(p.surface, p.accent, 0.04)!, p.surface],
                  ),
          ),
          child: ClipRRect(borderRadius: r, child: content),
        );
    }
  }
}

/// A [Card] in the style's own material.
class StyledCard extends StatelessWidget {
  const StyledCard({required this.child, this.margin, this.onTap, this.color, super.key});

  final Widget child;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin ?? const EdgeInsets.symmetric(vertical: 5),
    child: Surface(onTap: onTap, color: color, child: child),
  );
}

/// A tile on the dashboards, with an optional heading. Collapsed, only the
/// heading shows.
class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.title,
    this.icon,
    this.trailing,
    this.controls = const [],
    this.collapsed = false,
    this.padding,
    this.expand = false,
    this.bleed = false,
    super.key,
  });

  /// The content reaches the panel's sides, as a list of tiles does.
  final bool bleed;

  final Widget child;
  final String? title;
  final IconData? icon;
  final Widget? trailing;

  /// Small buttons at the end of the heading, such as collapse.
  final List<Widget> controls;
  final bool collapsed;

  /// The style's own when null.
  final EdgeInsets? padding;

  /// The content fills the panel's height, as in the full-screen grid.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final headingStyle = d.heading(p);
    final heading = title == null
        ? null
        : Padding(
            padding: EdgeInsets.only(bottom: collapsed ? 0 : 10),
            // In a narrow card the icon gives way, so the title is not cut.
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  if (icon != null &&
                      box.maxWidth >= 170 &&
                      d.style != AppStyle.minimal &&
                      d.style != AppStyle.terminal) ...[
                    if (d.style == AppStyle.expressive)
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.16),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, size: 16, color: p.accent),
                      )
                    else
                      Icon(icon, size: 16, color: headingStyle.color),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      d.headingText(title!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: headingStyle,
                    ),
                  ),
                  // Held to the right edge: a Flexible here would split the
                  // free space with the title and leave it in the middle.
                  if (trailing != null) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      key: const Key('panel-trailing'),
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.5),
                      child: trailing!,
                    ),
                  ],
                  ...controls,
                ],
              ),
            ),
          );
    final inset = padding ?? d.panelPadding;
    if (bleed) {
      // A list runs edge to edge under the heading.
      return Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (heading != null)
              Padding(
                padding: inset.copyWith(bottom: collapsed ? inset.bottom : 0),
                child: heading,
              ),
            if (!collapsed) Padding(padding: const EdgeInsets.only(bottom: 6), child: child),
          ],
        ),
      );
    }
    return Surface(
      child: Padding(
        padding: inset,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: expand && !collapsed ? MainAxisSize.max : MainAxisSize.min,
          children: [
            ?heading,
            if (collapsed)
              const SizedBox.shrink()
            else if (expand)
              Expanded(child: child)
            else
              child,
          ],
        ),
      ),
    );
  }
}

/// A compact icon button for a panel's heading.
class PanelControl extends StatelessWidget {
  const PanelControl({required this.icon, required this.tooltip, this.onPressed, super.key});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed == null
        ? null
        : () {
            Design.of(context).tick();
            onPressed!();
          },
    icon: Icon(icon, size: 18),
    color: Palette.of(context).muted,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 30, height: 30),
  );
}

/// A small coloured label, such as a temperature or a count.
class Pill extends StatelessWidget {
  const Pill(this.text, {this.color, super.key});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final shown = color ?? p.accent;
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: d.style == AppStyle.brutal ? p.text : shown,
        fontSize: 12,
        fontWeight: d.style == AppStyle.brutal ? FontWeight.w900 : FontWeight.w700,
        fontFeatures: tabular,
      ),
    );
    final decoration = switch (d.style) {
      AppStyle.terminal => BoxDecoration(border: Border.all(color: shown.withValues(alpha: 0.7))),
      AppStyle.brutal => BoxDecoration(
        color: _over(shown, 0.35, p.surface),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: p.text, width: 1.5),
      ),
      AppStyle.minimal => BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.border),
      ),
      _ => BoxDecoration(
        color: shown.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
      ),
    };
    return DecoratedBox(
      decoration: decoration,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: d.style == AppStyle.expressive ? 4 : 2,
        ),
        child: label,
      ),
    );
  }
}

/// A dot for a state: glowing, square or plain, as the style draws it.
class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {this.size = 10, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = Design.of(context);
    final glow = d.style == AppStyle.classic || d.style == AppStyle.glass;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: d.squareDots ? BoxShape.rectangle : BoxShape.circle,
        border: d.style == AppStyle.brutal
            ? Border.all(color: Palette.of(context).text, width: 1.5)
            : null,
        boxShadow: glow
            ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: size * 0.8)]
            : null,
      ),
    );
  }
}

/// A progress bar in the style's shape.
class Bar extends StatelessWidget {
  const Bar({required this.fraction, this.color, this.height = 6, super.key});

  final double? fraction;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final shown = color ?? p.level(fraction ?? 0);
    final thickness = switch (d.style) {
      AppStyle.minimal => math.min(height, 3.0),
      AppStyle.brutal => height + 4,
      _ => height,
    };
    final bar = LinearProgressIndicator(
      value: fraction?.clamp(0, 1),
      minHeight: thickness,
      color: shown,
      backgroundColor: d.style == AppStyle.brutal ? p.surface : null,
    );
    return switch (d.style) {
      // The border is painted over the bar, or the bar would cover it.
      AppStyle.brutal => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: Border.all(color: p.text, width: 2)),
        child: bar,
      ),
      AppStyle.terminal => bar,
      _ => ClipRRect(borderRadius: BorderRadius.circular(thickness), child: bar),
    };
  }
}

/// A figure with how full it is: a ring, a wavy ring, a glowing ring, a text
/// bar, a block or a hairline, as the style draws it.
class Gauge extends StatelessWidget {
  const Gauge({
    required this.fraction,
    required this.label,
    this.color,
    this.figureSize = 26,
    super.key,
  });

  final double? fraction;
  final String label;
  final Color? color;
  final double figureSize;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    final shown = color ?? p.level(fraction ?? 0);
    final value = fraction?.clamp(0, 1).toDouble();
    final figure = d.figure(p, figureSize);
    if (d.roundGauge) {
      final stroke = d.gauge == GaugeKind.glow ? 6.0 : 9.0;
      return Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: CustomPaint(
            painter: _RingPainter(
              kind: d.gauge,
              fraction: value,
              color: shown,
              track: switch (d.gauge) {
                GaugeKind.wavy => shown.withValues(alpha: 0.22),
                GaugeKind.glow => p.text.withValues(alpha: 0.09),
                _ => p.border,
              },
              stroke: stroke,
            ),
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(stroke + 8),
                child: FittedBox(child: Text(label, style: figure)),
              ),
            ),
          ),
        ),
      );
    }
    final Widget meter = switch (d.gauge) {
      GaugeKind.ascii => Text(
        _asciiBar(value),
        maxLines: 1,
        style: TextStyle(
          color: shown,
          fontFamily: 'monospace',
          fontFamilyFallback: Design.monoFallback,
          fontSize: 13,
          letterSpacing: -0.5,
        ),
      ),
      GaugeKind.block => Container(
        height: 18,
        decoration: BoxDecoration(
          color: p.surface,
          border: Border.all(color: p.text, width: 2.5),
        ),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: value ?? 0,
          heightFactor: 1,
          child: ColoredBox(color: shown),
        ),
      ),
      _ => SizedBox(
        height: 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: p.border),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value ?? 0,
              child: ColoredBox(color: shown),
            ),
          ],
        ),
      ),
    };
    return LayoutBuilder(
      builder: (context, box) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: box.hasBoundedWidth ? box.maxWidth : 160,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                label,
                maxLines: 1,
                style: figure.copyWith(
                  fontSize: figure.fontSize! * (d.gauge == GaugeKind.line ? 1.15 : 1.2),
                  height: 1.1,
                ),
              ),
              SizedBox(height: d.gauge == GaugeKind.line ? 12 : 8),
              if (d.gauge == GaugeKind.ascii)
                FittedBox(alignment: Alignment.centerLeft, child: meter)
              else
                meter,
            ],
          ),
        ),
      ),
    );
  }

  /// `[██████░░░░░░░░░░]`, or dots while the value is unknown.
  static String _asciiBar(double? fraction, [int cells = 16]) {
    if (fraction == null) return '[${'·' * cells}]';
    final filled = (fraction * cells).round().clamp(0, cells);
    return '[${'█' * filled}${'░' * (cells - filled)}]';
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.kind,
    required this.fraction,
    required this.color,
    required this.track,
    required this.stroke,
  });

  final GaugeKind kind;
  final double? fraction;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final wavy = kind == GaugeKind.wavy;
    // Thinner in small rings, so the wave stays a wave and not a blob.
    final line = wavy ? math.min(stroke, size.shortestSide * 0.08) : stroke;
    final amplitude = wavy ? math.min(2.2, line * 0.4) : 0.0;
    final rect = (Offset.zero & size).deflate(line / 2 + amplitude);
    final value = fraction ?? 0;
    const start = -math.pi / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = wavy ? line * 0.45 : stroke
      ..color = track;
    switch (kind) {
      case GaugeKind.wavy:
        // Material 3 Expressive: a wavy active arc, a gap, then a flat track
        // ending in a stop dot.
        final radius = rect.width / 2;
        final gap = (line * 1.6) / radius;
        final sweep = 2 * math.pi * value;
        if (value < 0.995) {
          final from = value > 0 ? start + sweep + gap : start;
          final to = start + 2 * math.pi - (value > 0 ? gap : 0);
          if (to > from) canvas.drawArc(rect, from, to - from, false, trackPaint);
          final stop = Offset(
            rect.center.dx + radius * math.cos(to),
            rect.center.dy + radius * math.sin(to),
          );
          canvas.drawCircle(stop, line * 0.3, Paint()..color = color);
        }
        if (value <= 0) return;
        final path = Path();
        // About one wave every 16 logical pixels of the circle.
        final waves = math.max(8, (2 * math.pi * radius / 16).round());
        final steps = math.max(8, (sweep * radius / 1.5).round());
        for (var i = 0; i <= steps; i++) {
          final angle = start + sweep * i / steps;
          final r = radius + amplitude * math.sin(waves * (angle - start));
          final point = Offset(
            rect.center.dx + r * math.cos(angle),
            rect.center.dy + r * math.sin(angle),
          );
          if (i == 0) {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = line * 0.45
            ..color = color,
        );
      case GaugeKind.glow:
        canvas.drawArc(rect, 0, 2 * math.pi, false, trackPaint);
        if (value <= 0) return;
        final arc = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = stroke
          ..color = color;
        canvas.drawArc(
          rect,
          start,
          2 * math.pi * value,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = stroke * 2.2
            ..color = color.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
        );
        canvas.drawArc(rect, start, 2 * math.pi * value, false, arc);
      case _:
        canvas.drawArc(rect, 0, 2 * math.pi, false, trackPaint);
        if (value <= 0) return;
        final arc = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..shader = SweepGradient(
            startAngle: start,
            endAngle: 3 * math.pi / 2,
            colors: [color.withValues(alpha: 0.55), color],
            stops: [0, value],
            transform: const GradientRotation(start),
          ).createShader(rect);
        canvas.drawArc(rect, start, 2 * math.pi * value, false, arc);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.kind != kind ||
      old.fraction != fraction ||
      old.color != color ||
      old.track != track ||
      old.stroke != stroke;
}

/// One line of a chart: its values, oldest first, and its colour.
typedef ChartLine = (List<double> values, Color color);

/// Lines over the last few minutes, newest on the right, drawn as the style
/// draws charts.
class Sparkline extends StatelessWidget {
  const Sparkline({required this.lines, required this.capacity, this.max, super.key});

  final List<ChartLine> lines;

  /// How many values fill the width.
  final int capacity;

  /// The top of the chart; the largest value when null.
  final double? max;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return CustomPaint(
      size: Size.infinite,
      painter: _SparkPainter(
        lines: lines,
        capacity: capacity,
        max: max,
        style: Design.of(context).style,
        grid: p.border,
        ink: p.text,
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({
    required this.lines,
    required this.capacity,
    required this.max,
    required this.style,
    required this.grid,
    required this.ink,
  });

  final List<ChartLine> lines;
  final int capacity;
  final double? max;
  final AppStyle style;
  final Color grid;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    switch (style) {
      case AppStyle.classic:
        for (final y in [0.0, 0.5, 1.0]) {
          final dy = (size.height - 1) * y + 0.5;
          canvas.drawLine(Offset(0, dy), Offset(size.width, dy), gridPaint);
        }
      case AppStyle.terminal:
        for (final y in [0.0, 0.5, 1.0]) {
          final dy = (size.height - 1) * y + 0.5;
          for (var x = 0.0; x < size.width; x += 4) {
            canvas.drawRect(Rect.fromLTWH(x, dy, 1, 1), gridPaint);
          }
        }
      case AppStyle.brutal:
        canvas.drawRect(Rect.fromLTWH(0, size.height - 2, size.width, 2), Paint()..color = ink);
      case AppStyle.expressive || AppStyle.glass || AppStyle.minimal:
        break;
    }
    var top = max ?? 0;
    if (max == null) {
      for (final (values, _) in lines) {
        for (final value in values) {
          top = math.max(top, value);
        }
      }
    }
    if (top <= 0) return;
    final (stroke, area) = switch (style) {
      AppStyle.classic => (2.0, 0.35),
      AppStyle.expressive => (3.0, 0.22),
      AppStyle.glass => (2.0, 0.18),
      AppStyle.terminal => (1.5, 0.0),
      AppStyle.brutal => (3.0, 0.0),
      AppStyle.minimal => (1.25, 0.0),
    };
    final step = size.width / math.max(1, capacity - 1);
    for (final (values, color) in lines) {
      if (values.length < 2) continue;
      final start = size.width - step * (values.length - 1);
      Offset point(int index) => Offset(
        start + step * index,
        size.height - (values[index] / top).clamp(0, 1) * (size.height - 2) - 1,
      );
      final line = Path()..moveTo(point(0).dx, point(0).dy);
      for (var index = 1; index < values.length; index++) {
        final previous = point(index - 1);
        final current = point(index);
        if (style == AppStyle.terminal) {
          line
            ..lineTo(current.dx, previous.dy)
            ..lineTo(current.dx, current.dy);
        } else if (style == AppStyle.brutal) {
          line.lineTo(current.dx, current.dy);
        } else {
          final middle = (previous.dx + current.dx) / 2;
          line.cubicTo(middle, previous.dy, middle, current.dy, current.dx, current.dy);
        }
      }
      if (area > 0) {
        final fill = Path.from(line)
          ..lineTo(point(values.length - 1).dx, size.height)
          ..lineTo(start, size.height)
          ..close();
        canvas.drawPath(
          fill,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: area),
                color.withValues(alpha: 0),
              ],
            ).createShader(Offset.zero & size),
        );
      }
      final pen = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = style == AppStyle.brutal ? StrokeJoin.miter : StrokeJoin.round
        ..strokeCap = style == AppStyle.terminal ? StrokeCap.butt : StrokeCap.round
        ..color = color;
      if (style == AppStyle.glass) {
        canvas.drawPath(
          line,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 3
            ..color = color.withValues(alpha: 0.4)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawPath(line, pen);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.lines != lines ||
      old.capacity != capacity ||
      old.max != max ||
      old.style != style ||
      old.grid != grid ||
      old.ink != ink;
}

/// One tab of [AppNavBar].
typedef NavItem = ({IconData icon, IconData selectedIcon, String label});

/// The bottom navigation: a bar along the edge, or a floating capsule as in
/// Material 3 Expressive and iOS 26.
class AppNavBar extends StatelessWidget {
  const AppNavBar({
    required this.items,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final List<NavItem> items;
  final int selected;
  final ValueChanged<int> onSelected;

  void _select(BuildContext context, int index) {
    if (index != selected) Design.of(context).tick();
    onSelected(index);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final d = Design.of(context);
    if (!d.floatingNav) {
      return NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (index) => _select(context, index),
        destinations: [
          for (final item in items)
            NavigationDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon),
              label: item.label,
            ),
        ],
      );
    }
    final pill = d.controlRadius >= 99 ? 99.0 : d.radius;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Center(
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Surface(
            radius: pill,
            elevated: true,
            child: Padding(
              padding: const EdgeInsets.all(6),
              // On a narrow phone, with a long label open, it shrinks a little
              // rather than run off the capsule.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, item) in items.indexed)
                      Semantics(
                        selected: index == selected,
                        button: true,
                        label: item.label,
                        child: Tooltip(
                          message: item.label,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(pill),
                            onTap: () => _select(context, index),
                            child: AnimatedContainer(
                              duration: motion,
                              curve: Curves.easeOutBack,
                              padding: EdgeInsets.symmetric(
                                horizontal: index == selected ? 18 : 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: index == selected
                                    ? (d.style == AppStyle.glass
                                          ? p.accent.withValues(alpha: 0.28)
                                          : p.accent)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    index == selected ? item.selectedIcon : item.icon,
                                    size: 22,
                                    color: index == selected
                                        ? (d.style == AppStyle.glass ? p.text : p.onAccent)
                                        : p.muted,
                                  ),
                                  AnimatedSize(
                                    duration: motion,
                                    curve: Curves.easeOutCubic,
                                    child: index == selected
                                        ? Padding(
                                            padding: const EdgeInsets.only(left: 8),
                                            child: Text(
                                              item.label,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: d.style == AppStyle.glass
                                                    ? p.text
                                                    : p.onAccent,
                                              ),
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
