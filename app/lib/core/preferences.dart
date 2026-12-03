import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'servers.dart';

/// Whole design languages, not just colours: each has its own shapes, type,
/// gauges, charts and navigation.
enum AppStyle { classic, expressive, glass, terminal, brutal, minimal }

/// The colour the style is drawn in; [system] follows the wallpaper (Android 12+).
enum AppColor { system, midnight, graphite, aurora, forest, ocean }

enum AppMode { system, light, dark }

enum AppDensity { comfortable, compact }

/// Card widths offered in the size menu, in twelfths of the board. Dragging a
/// corner may leave any width from [minCardSpan] to 12.
const cardSpans = [3, 4, 6, 8, 12];
const minCardSpan = 2;

/// How often the live figures may come, in milliseconds. Two seconds is what
/// the agent did before it took a pace, and what an older agent still does.
const refreshIntervals = [500, 1000, 2000, 5000, 10000, 15000, 30000];
const defaultRefreshMs = 2000;

/// Card heights, in rows of the board's grid. Scrolling, a row is
/// [boardRowHeight] pixels; on a board that fills the screen the rows share
/// its height in proportion.
const minCardRows = 2;
const maxCardRows = 12;
const boardRowHeight = 48.0;

/// The heights offered in the size menu: short, medium and tall.
const cardRowPresets = [3, 5, 8];

/// The dashboard cards, in their default order.
const defaultCardOrder = [
  'cpu',
  'memory',
  'network',
  'array',
  'disks:Parity',
  'disks:Data',
  'disks:Cache',
  'disks:Flash',
  'disks:Other',
];

/// The full-screen board has its own layout, as a phone lying down has other
/// room than one held upright; its cards' ids start with this.
const fullBoardPrefix = 'full:';

/// The full-screen cards, in their default order: figures, then lists.
const defaultFullOrder = [
  'full:cpu',
  'full:memory',
  'full:network',
  'full:array',
  'full:docker',
  'full:vms',
  'full:disks',
];

bool isFullBoardCard(String id) => id.startsWith(fullBoardPrefix);

/// How one dashboard card is shown. Null keeps the card's own default.
class CardLayout {
  const CardLayout({this.span, this.rows, this.collapsed = false, this.hidden = false});

  factory CardLayout.fromJson(Map<String, dynamic> json) {
    // Builds before 0.8 saved small, medium or large; early 0.8 builds a
    // height of 1 to 3.
    int? fromLevel(Object? level) => switch (level) {
      1 => cardRowPresets[0],
      2 => cardRowPresets[1],
      3 => cardRowPresets[2],
      _ => null,
    };
    final (oldSpan, oldRows) = switch (json['size']) {
      'small' => (6, fromLevel(1)),
      'medium' => (6, fromLevel(2)),
      'large' => (12, fromLevel(3)),
      _ => (null, fromLevel(json['height'])),
    };
    final span = json['span'];
    final rows = json['rows'];
    return CardLayout(
      span: span is int && span >= minCardSpan && span <= 12 ? span : oldSpan,
      rows: rows is int && rows >= minCardRows && rows <= maxCardRows ? rows : oldRows,
      collapsed: json['collapsed'] == true,
      hidden: json['hidden'] == true,
    );
  }

  final int? span;
  final int? rows;
  final bool collapsed;
  final bool hidden;

  CardLayout copyWith({int? span, int? rows, bool? collapsed, bool? hidden}) => CardLayout(
    span: span ?? this.span,
    rows: rows ?? this.rows,
    collapsed: collapsed ?? this.collapsed,
    hidden: hidden ?? this.hidden,
  );

  Map<String, dynamic> toJson() => {
    'span': ?span,
    'rows': ?rows,
    if (collapsed) 'collapsed': true,
    if (hidden) 'hidden': true,
  };
}

/// What the person chose for the look; it stays on this phone.
class Preferences {
  const Preferences({
    this.style = AppStyle.classic,
    this.color = AppColor.midnight,
    this.mode = AppMode.system,
    this.density = AppDensity.comfortable,
    this.floatingNav,
    this.haptics = true,
    this.refreshMs = defaultRefreshMs,
    this.cards = const {},
    this.order = const [],
  });

  /// Anything unknown or malformed falls back to the defaults.
  factory Preferences.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return const Preferences();
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.asNameMap()[name] ?? fallback;
    final cards = json['cards'];
    final order = json['order'];
    // Builds before 0.8 had one setting, where "light" was a theme.
    final oldTheme = json['theme'];
    final floating = json['floatingNav'];
    return Preferences(
      style: pick(AppStyle.values, json['style'], AppStyle.classic),
      color: pick(AppColor.values, json['color'] ?? oldTheme, AppColor.midnight),
      mode: oldTheme == 'light'
          ? AppMode.light
          : pick(AppMode.values, json['mode'], AppMode.system),
      density: pick(AppDensity.values, json['density'], AppDensity.comfortable),
      floatingNav: floating is bool ? floating : null,
      haptics: json['haptics'] != false,
      refreshMs: refreshIntervals.contains(json['refreshMs'])
          ? json['refreshMs'] as int
          : defaultRefreshMs,
      cards: {
        if (cards is Map<String, dynamic>)
          for (final MapEntry(:key, :value) in cards.entries)
            if (value is Map<String, dynamic>) key: CardLayout.fromJson(value),
      },
      order: [
        if (order is List)
          for (final id in order)
            if (id is String) id,
      ],
    );
  }

  final AppStyle style;
  final AppColor color;
  final AppMode mode;
  final AppDensity density;

  /// Null follows the style: the glass and expressive styles float it.
  final bool? floatingNav;
  final bool haptics;

  /// How often the live figures come, in milliseconds; one of [refreshIntervals].
  final int refreshMs;

  /// By card id, such as `cpu` or `disks:Data`.
  final Map<String, CardLayout> cards;

  /// Card ids in the order chosen; cards missing from it keep their default place.
  final List<String> order;

  bool get navFloats => floatingNav ?? (style == AppStyle.glass || style == AppStyle.expressive);

  CardLayout card(String id) => cards[id] ?? const CardLayout();

  /// The chosen width, or the card's default. On the dashboard, CPU and memory
  /// side by side and everything else across; full screen, four figures in a
  /// row over three lists.
  int spanOf(String id) =>
      card(id).span ??
      switch (id) {
        'cpu' || 'memory' => 6,
        'full:docker' || 'full:vms' || 'full:disks' => 4,
        _ when isFullBoardCard(id) => 3,
        _ => 12,
      };

  /// The chosen height in grid rows, or the card's default: on the dashboard
  /// about 240 pixels; full screen, the figures and the lists alike.
  int rowsOf(String id) => card(id).rows ?? 5;

  bool collapsed(String id) => card(id).collapsed;

  bool hidden(String id) => card(id).hidden;

  /// [ids] in the chosen order; ones never moved keep their default place.
  List<String> arrange(Iterable<String> ids) {
    // putIfAbsent keeps the chosen place of an id that is also a default.
    final ranks = <String, int>{};
    for (final (index, id) in [...order, ...defaultCardOrder, ...defaultFullOrder].indexed) {
      ranks.putIfAbsent(id, () => index);
    }
    final present = ids.toList();
    int placeOf(String id) => ranks[id] ?? ranks.length + present.indexOf(id);
    return [...present]..sort((a, b) => placeOf(a).compareTo(placeOf(b)));
  }

  Preferences copyWith({
    AppStyle? style,
    AppColor? color,
    AppMode? mode,
    AppDensity? density,
    bool? floatingNav,
    bool? haptics,
    int? refreshMs,
    Map<String, CardLayout>? cards,
    List<String>? order,
  }) => Preferences(
    style: style ?? this.style,
    color: color ?? this.color,
    mode: mode ?? this.mode,
    density: density ?? this.density,
    floatingNav: floatingNav ?? this.floatingNav,
    haptics: haptics ?? this.haptics,
    refreshMs: refreshMs ?? this.refreshMs,
    cards: cards ?? this.cards,
    order: order ?? this.order,
  );

  Map<String, dynamic> toJson() => {
    'style': style.name,
    'color': color.name,
    'mode': mode.name,
    'density': density.name,
    'floatingNav': ?floatingNav,
    'haptics': haptics,
    'refreshMs': refreshMs,
    'cards': {for (final MapEntry(:key, :value) in cards.entries) key: value.toJson()},
    'order': order,
  };
}

final preferencesProvider = AsyncNotifierProvider<PreferencesNotifier, Preferences>(
  PreferencesNotifier.new,
);

class PreferencesNotifier extends AsyncNotifier<Preferences> {
  static const _key = 'preferences';

  @override
  Future<Preferences> build() async {
    final text = await ref.watch(secretStoreProvider).read(_key);
    if (text == null) return const Preferences();
    try {
      return Preferences.fromJson(jsonDecode(text));
    } on FormatException {
      return const Preferences();
    }
  }

  Preferences get _current => state.value ?? const Preferences();

  Future<void> _change(Preferences Function(Preferences) change) => _save(change(_current));

  Future<void> setStyle(AppStyle style) => _change((p) => p.copyWith(style: style));

  Future<void> setColor(AppColor color) => _change((p) => p.copyWith(color: color));

  Future<void> setMode(AppMode mode) => _change((p) => p.copyWith(mode: mode));

  Future<void> setDensity(AppDensity density) => _change((p) => p.copyWith(density: density));

  Future<void> setFloatingNav(bool floating) => _change((p) => p.copyWith(floatingNav: floating));

  Future<void> setHaptics(bool on) => _change((p) => p.copyWith(haptics: on));

  Future<void> setRefresh(int ms) {
    if (!refreshIntervals.contains(ms)) throw ArgumentError.value(ms, 'ms');
    return _change((p) => p.copyWith(refreshMs: ms));
  }

  Future<void> resize(String id, {int? span, int? rows}) =>
      resizeMany({id: (span: span, rows: rows)});

  /// Several cards at once, as when widening one narrows its neighbours.
  Future<void> resizeMany(Map<String, ({int? span, int? rows})> sizes) {
    final current = _current;
    return _save(
      current.copyWith(
        cards: {
          ...current.cards,
          for (final MapEntry(key: id, value: (:span, :rows)) in sizes.entries)
            id: current
                .card(id)
                .copyWith(
                  span: span?.clamp(minCardSpan, 12),
                  rows: rows?.clamp(minCardRows, maxCardRows),
                ),
        },
      ),
    );
  }

  Future<void> toggleCollapsed(String id) =>
      _card(id, (layout) => layout.copyWith(collapsed: !layout.collapsed));

  Future<void> toggleHidden(String id) =>
      _card(id, (layout) => layout.copyWith(hidden: !layout.hidden));

  /// Moves [id] one place among [shown], the cards on the dashboard now.
  Future<void> move(String id, int by, List<String> shown) {
    final current = _current;
    final ids = current.arrange(shown);
    final from = ids.indexOf(id);
    final to = from + by;
    if (from < 0 || to < 0 || to >= ids.length) return Future.value();
    ids
      ..removeAt(from)
      ..insert(to, id);
    final rest = current.order.where((other) => !ids.contains(other));
    return _save(current.copyWith(order: [...ids, ...rest]));
  }

  /// Every dashboard card back to its default size, place and visibility; the
  /// full-screen board keeps its own.
  Future<void> resetDashboard() => _reset((id) => !isFullBoardCard(id));

  /// The same for the full-screen board, leaving the dashboard as it is.
  Future<void> resetFullBoard() => _reset(isFullBoardCard);

  Future<void> _reset(bool Function(String id) which) {
    final current = _current;
    return _save(
      current.copyWith(
        cards: {
          for (final MapEntry(:key, :value) in current.cards.entries)
            if (!which(key)) key: value,
        },
        order: [
          for (final id in current.order)
            if (!which(id)) id,
        ],
      ),
    );
  }

  Future<void> _card(String id, CardLayout Function(CardLayout) change) {
    final current = _current;
    return _save(current.copyWith(cards: {...current.cards, id: change(current.card(id))}));
  }

  Future<void> _save(Preferences next) async {
    // Shown at once; written in the background.
    state = AsyncData(next);
    await ref.read(secretStoreProvider).write(_key, jsonEncode(next.toJson()));
  }
}
