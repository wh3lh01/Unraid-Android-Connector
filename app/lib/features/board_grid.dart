import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/preferences.dart';
import 'card_editing.dart';
import 'ui.dart';

/// One card on a [BoardGrid].
class BoardCard {
  const BoardCard({
    required this.id,
    required this.minWidth,
    required this.child,
    this.natural = false,
  });

  final String id;

  /// Narrower than this, the card takes more columns than chosen, so a
  /// quarter on a tablet is a half on a phone.
  final double minWidth;

  /// As tall as its content, such as a list of disks or a minimized card,
  /// instead of its chosen rows.
  final bool natural;

  /// Fills the box it is given, unless [natural].
  final Widget child;
}

/// The size of a card and its row when a corner was grabbed, and how the
/// board measured them.
class _Measure {
  const _Measure({
    required this.row,
    required this.spans,
    required this.mins,
    required this.width,
    required this.height,
    required this.column,
    required this.gap,
    required this.unit,
    required this.fits,
    required this.room,
    required this.units,
    required this.rowUnits,
  });

  /// The cards sharing the row, in order.
  final List<BoardCard> row;

  /// Their widths in columns as shown, and the narrowest each may be.
  final Map<String, int> spans;
  final Map<String, int> mins;

  /// The grabbed card's width, and its row's height (null where the row
  /// follows its content).
  final double width;
  final double? height;

  final double column;
  final double gap;

  /// The pixels of one grid row.
  final double unit;

  /// Whether the rows share the board's height, of which [room] is free of
  /// gaps and [units] the rows in all; [rowUnits] are this row's.
  final bool fits;
  final double room;
  final int units;
  final int rowUnits;
}

/// Cards on a twelve-column grid, laid out in rows. Each card keeps the width
/// chosen for it where the screen allows. A row is as tall as its tallest
/// card, and every card in it is stretched to that height.
///
/// Where [fill] is set and the board has a bounded height, the rows share it
/// in proportion to their heights and nothing scrolls, unless that would make
/// a row too short to read; then the rows scroll.
///
/// While [editing], dragging a card's corner sizes it: wider takes columns
/// from the cards beside it, down to the narrowest they can be, and once
/// they cannot give more the card takes a row of its own; narrower gives the
/// columns back to the next card. Taller or shorter sizes the whole row.
class BoardGrid extends ConsumerStatefulWidget {
  const BoardGrid({
    required this.cards,
    required this.prefs,
    required this.editing,
    required this.order,
    this.fill = false,
    super.key,
  });

  /// In the order chosen.
  final List<BoardCard> cards;
  final Preferences prefs;
  final bool editing;

  /// Every card's id on this board, shown or not, to move one among them.
  final List<String> order;
  final bool fill;

  /// Below this a filled row's cards cannot show their title and a figure.
  static const shortestRow = 72.0;

  @override
  ConsumerState<BoardGrid> createState() => _BoardGridState();
}

class _BoardGridState extends ConsumerState<BoardGrid> {
  /// What is shown while a corner is dragged, by card id; null otherwise.
  Map<String, int>? _spans;
  Map<String, int>? _rows;

  /// How the board was when the corner was grabbed.
  _Measure? _start;

  int _span(String id) => _spans?[id] ?? widget.prefs.spanOf(id);

  int _rowsOf(String id) => _rows?[id] ?? widget.prefs.rowsOf(id);

  @override
  Widget build(BuildContext context) {
    final gap = Design.of(context).gap;
    final prefs = widget.prefs;
    final editing = widget.editing;
    final shown = [
      for (final card in widget.cards)
        if (editing || !prefs.hidden(card.id)) card,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final column = (width + gap) / 12;
        int minSpan(BoardCard card) {
          for (var span = minCardSpan; span < 12; span++) {
            if (column * span - gap >= card.minWidth) return span;
          }
          return 12;
        }

        int chosen(BoardCard card) => _span(card.id).clamp(minCardSpan, 12);

        // Each card as wide as chosen, no narrower than it can be. Cards
        // chosen to share a row keep sharing it on a narrower screen: the
        // widest give way to those that had to widen.
        final widths = <String, int>{};
        int spanOf(BoardCard card) => widths[card.id]!;
        final rows = <List<BoardCard>>[];
        for (final card in shown) {
          widths[card.id] = chosen(card).clamp(minSpan(card), 12);
          final row = rows.isEmpty ? null : rows.last;
          if (row == null) {
            rows.add([card]);
            continue;
          }
          final members = [...row, card];
          int sum(int Function(BoardCard) of) => members.fold<int>(0, (total, c) => total + of(c));
          var over = sum(spanOf) - 12;
          if (over <= 0) {
            row.add(card);
            continue;
          }
          final trial = {for (final c in members) c.id: spanOf(c)};
          if (sum(chosen) <= 12 && sum(minSpan) <= 12) {
            while (over > 0) {
              final widest = members.reduce(
                (a, b) => trial[a.id]! - minSpan(a) >= trial[b.id]! - minSpan(b) ? a : b,
              );
              trial[widest.id] = trial[widest.id]! - 1;
              over--;
            }
            widths.addAll(trial);
            row.add(card);
          } else {
            rows.add([card]);
          }
        }

        // A row of cards that follow their content still takes a share of a
        // filled board.
        int unitsOf(List<BoardCard> row) => row.every((card) => card.natural)
            ? minCardRows
            : row.where((card) => !card.natural).map((card) => _rowsOf(card.id)).reduce(math.max);
        final units = rows.fold<int>(0, (sum, row) => sum + unitsOf(row));
        final bounded = widget.fill && box.hasBoundedHeight;
        final room = bounded ? box.maxHeight - gap * math.max(0, rows.length - 1) : 0.0;
        final fitUnit = units == 0 ? 0.0 : room / units;
        final fits =
            bounded &&
            rows.isNotEmpty &&
            rows.every((row) => unitsOf(row) * fitUnit >= BoardGrid.shortestRow);
        // Too many rows to share the screen: they scroll, the shortest just
        // tall enough to read and the others in proportion.
        final unit = fits
            ? fitUnit
            : bounded && rows.isNotEmpty
            ? math.max(fitUnit, BoardGrid.shortestRow / rows.map(unitsOf).reduce(math.min))
            : boardRowHeight;

        Widget row(List<BoardCard> cards) {
          final total = cards.fold<int>(0, (sum, card) => sum + spanOf(card));
          // Rows not filled are stretched, except while arranging: then each
          // card is as wide as it will be wherever it lands.
          final spare = editing && total < 12 ? 12 - total : 0;
          final inner = width - gap * (cards.length - (spare > 0 ? 0 : 1));
          final rowUnits = unitsOf(cards);
          final height = fits || cards.every((card) => card.natural) ? null : rowUnits * unit;
          return Row(
            crossAxisAlignment: fits ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            children: [
              for (final (index, card) in cards.indexed) ...[
                if (index > 0) SizedBox(width: gap),
                Expanded(
                  flex: spanOf(card),
                  child: SizedBox(
                    height: card.natural && !fits ? null : height,
                    child: _cell(
                      card,
                      _Measure(
                        row: cards,
                        spans: {for (final other in cards) other.id: spanOf(other)},
                        mins: {for (final other in cards) other.id: minSpan(other)},
                        width: inner * spanOf(card) / (total + spare),
                        height: card.natural ? null : (fits ? rowUnits * fitUnit : height),
                        column: column,
                        gap: gap,
                        unit: unit,
                        fits: fits,
                        room: room,
                        units: units,
                        rowUnits: rowUnits,
                      ),
                    ),
                  ),
                ),
              ],
              if (spare > 0) ...[SizedBox(width: gap), Spacer(flex: spare)],
            ],
          );
        }

        if (fits) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, cards) in rows.indexed) ...[
                if (index > 0) SizedBox(height: gap),
                Expanded(flex: unitsOf(cards), child: row(cards)),
              ],
            ],
          );
        }
        final children = [
          for (final (index, cards) in rows.indexed) ...[
            if (index > 0) SizedBox(height: gap),
            row(cards),
          ],
        ];
        if (bounded) return ListView(padding: EdgeInsets.zero, children: children);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
      },
    );
  }

  Widget _cell(BoardCard card, _Measure measure) {
    if (!widget.editing) return card.child;
    final prefs = widget.prefs;
    final notifier = ref.read(preferencesProvider.notifier);
    return CardEditFrame(
      hidden: prefs.hidden(card.id),
      span: measure.spans[card.id]!,
      rows: card.natural ? null : _rowsOf(card.id),
      onMove: (by) => notifier.move(card.id, by, widget.order),
      onToggleHidden: () => notifier.toggleHidden(card.id),
      onWidth: (span) => _save(
        measure,
        _widths(measure, card.id, span.clamp(measure.mins[card.id]!, 12), across: false),
        const {},
      ),
      onHeight: (rows) => _save(measure, measure.spans, {
        for (final other in measure.row)
          if (!other.natural) other.id: rows,
      }),
      onDrag: (moved) => _drag(card, measure, moved),
      onDragEnd: _finish,
      child: card.child,
    );
  }

  /// The row's widths with [id] at [target] columns, taken from or given to
  /// the cards beside it. Where they cannot narrow enough, the card goes
  /// [across] the board, or keeps [target] and moves to the next row.
  static Map<String, int> _widths(_Measure measure, String id, int target, {bool across = true}) {
    final ids = [for (final card in measure.row) card.id];
    final spans = {...measure.spans};
    final at = ids.indexOf(id);
    final total = spans.values.fold<int>(0, (sum, span) => sum + span);
    final change = target - spans[id]!;
    if (change > 0) {
      // First what the row has spare, then the cards after it, then before.
      var needed = change - math.max(0, 12 - total).toInt();
      for (final other in [...ids.skip(at + 1), ...ids.take(at).toList().reversed]) {
        if (needed <= 0) break;
        final given = math.min(spans[other]! - measure.mins[other]!, needed);
        if (given > 0) {
          spans[other] = spans[other]! - given;
          needed -= given;
        }
      }
      if (needed > 0) return {...measure.spans, id: across ? 12 : target};
      spans[id] = target;
    } else if (change < 0) {
      spans[id] = target;
      // A full row stays full: the next card, or else the one before, widens.
      if (total >= 12 && ids.length > 1) {
        final other = at + 1 < ids.length ? ids[at + 1] : ids[at - 1];
        spans[other] = spans[other]! - change;
      }
    }
    return spans;
  }

  void _drag(BoardCard card, _Measure measure, Offset moved) {
    final start = _start ??= measure;
    final target = ((start.width + moved.dx + start.gap) / start.column).round().clamp(
      start.mins[card.id]!,
      12,
    );
    final spans = _widths(start, card.id, target);
    final rows = <String, int>{};
    final height = start.height;
    if (!card.natural && height != null) {
      final wanted = height + moved.dy;
      final others = start.units - start.rowUnits;
      // Sharing the screen, the row's rows are found from its share of the
      // height, so it follows the finger as the others give way.
      final double exact = !start.fits
          ? wanted / start.unit
          : others <= 0
          ? start.rowUnits.toDouble()
          : wanted >= start.room - 1
          ? maxCardRows.toDouble()
          : wanted * others / (start.room - wanted);
      final shown = exact.round().clamp(minCardRows, maxCardRows);
      for (final other in start.row) {
        if (!other.natural) rows[other.id] = shown;
      }
    }
    if (_spans != null && mapEquals(spans, _spans) && mapEquals(rows, _rows)) return;
    if (_spans != null) Design.of(context).tick();
    setState(() {
      _spans = spans;
      _rows = rows;
    });
  }

  void _finish() {
    final start = _start;
    final spans = _spans;
    final rows = _rows;
    _start = null;
    if (start != null && spans != null) _save(start, spans, rows ?? const {});
    setState(() {
      _spans = null;
      _rows = null;
    });
  }

  /// Keeps what changed from how the row was shown.
  void _save(_Measure measure, Map<String, int> spans, Map<String, int> rows) {
    final prefs = widget.prefs;
    final changes = <String, ({int? span, int? rows})>{};
    for (final card in measure.row) {
      final id = card.id;
      final span = spans[id] != measure.spans[id] ? spans[id] : null;
      final height = rows[id] != null && rows[id] != prefs.rowsOf(id) ? rows[id] : null;
      if (span != null || height != null) changes[id] = (span: span, rows: height);
    }
    if (changes.isEmpty) return;
    ref.read(preferencesProvider.notifier).resizeMany(changes);
  }
}
