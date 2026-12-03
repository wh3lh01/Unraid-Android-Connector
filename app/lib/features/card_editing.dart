import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/preferences.dart';
import '../l10n/l10n.dart';
import 'ui.dart';

/// Takes a drag from the first touch, so a list the card is in does not
/// scroll instead when the corner is pulled up or down.
class _Grab extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// A card being arranged: outlined, with a toolbar to move, hide and size it,
/// and a corner to drag. The card itself does not take touches meanwhile.
class CardEditFrame extends StatefulWidget {
  const CardEditFrame({
    required this.child,
    required this.hidden,
    required this.span,
    required this.rows,
    required this.onMove,
    required this.onToggleHidden,
    required this.onWidth,
    required this.onHeight,
    required this.onDrag,
    required this.onDragEnd,
    super.key,
  });

  final Widget child;
  final bool hidden;
  final int span;

  /// Its height in grid rows; null where the height follows the content.
  final int? rows;

  /// One place earlier (-1) or later (1).
  final ValueChanged<int> onMove;
  final VoidCallback onToggleHidden;
  final ValueChanged<int> onWidth;
  final ValueChanged<int> onHeight;

  /// How far the corner has moved since it was grabbed; zero when grabbed.
  final ValueChanged<Offset> onDrag;
  final VoidCallback onDragEnd;

  @override
  State<CardEditFrame> createState() => _CardEditFrameState();
}

class _CardEditFrameState extends State<CardEditFrame> {
  Offset _drag = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = Palette.of(context);
    final d = Design.of(context);
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.passthrough,
      children: [
        AbsorbPointer(
          child: Opacity(opacity: widget.hidden ? 0.35 : 1, child: widget.child),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(d.radius),
                border: Border.all(color: p.accent, width: 2),
              ),
            ),
          ),
        ),
        // Bottom left, so the title stays readable and the resize handle has
        // the other corner to itself.
        Positioned(
          left: 6,
          right: 40,
          bottom: 6,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.bottomLeft,
              child: Surface(
                elevated: true,
                radius: d.controlRadius >= 99 ? 99 : d.radius,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PanelControl(
                        icon: Icons.chevron_left,
                        tooltip: l10n.moveEarlier,
                        onPressed: () => widget.onMove(-1),
                      ),
                      PanelControl(
                        icon: Icons.chevron_right,
                        tooltip: l10n.moveLater,
                        onPressed: () => widget.onMove(1),
                      ),
                      PanelControl(
                        icon: widget.hidden
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        tooltip: widget.hidden ? l10n.showCard : l10n.hideCard,
                        onPressed: widget.onToggleHidden,
                      ),
                      SizeMenu(
                        span: widget.span,
                        rows: widget.rows,
                        onWidth: widget.onWidth,
                        onHeight: widget.onHeight,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: -6,
          bottom: -6,
          child: Tooltip(
            message: l10n.resizeCard,
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                _Grab: GestureRecognizerFactoryWithHandlers<_Grab>(_Grab.new, (grab) {
                  grab
                    // Measured from where the finger lands, so the card follows it.
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onStart = (_) {
                      _drag = Offset.zero;
                      widget.onDrag(_drag);
                    }
                    ..onUpdate = (details) {
                      _drag += details.delta;
                      widget.onDrag(_drag);
                    }
                    ..onEnd = (_) {
                      widget.onDragEnd();
                    }
                    ..onCancel = widget.onDragEnd;
                }),
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: p.accent,
                  shape: d.squareDots ? BoxShape.rectangle : BoxShape.circle,
                  border: Border.all(color: p.background, width: 3),
                ),
                child: Icon(Icons.open_in_full, size: 16, color: p.onAccent),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Width and height from a menu, for those who would rather not drag.
class SizeMenu extends StatelessWidget {
  const SizeMenu({
    required this.span,
    required this.rows,
    required this.onWidth,
    required this.onHeight,
    super.key,
  });

  final int span;

  /// Null where the card's height follows its content.
  final int? rows;
  final ValueChanged<int> onWidth;
  final ValueChanged<int> onHeight;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = Palette.of(context);
    String widthName(int span) => switch (span) {
      3 => '¼',
      4 => '⅓',
      6 => '½',
      8 => '⅔',
      _ => l10n.widthFull,
    };
    String heightName(int index) => switch (index) {
      0 => l10n.heightLow,
      1 => l10n.heightMedium,
      _ => l10n.heightTall,
    };
    PopupMenuItem<(bool, int)> label(String text) => PopupMenuItem(
      enabled: false,
      height: 32,
      child: Text(text, style: TextStyle(fontSize: 12, color: p.muted)),
    );
    return SizedBox(
      width: 30,
      height: 30,
      child: PopupMenuButton<(bool, int)>(
        tooltip: l10n.cardSize,
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: Icon(Icons.aspect_ratio, color: p.muted),
        onSelected: (choice) {
          Design.of(context).tick();
          final (isWidth, value) = choice;
          isWidth ? onWidth(value) : onHeight(value);
        },
        itemBuilder: (_) => [
          label(l10n.cardWidth),
          for (final option in cardSpans)
            CheckedPopupMenuItem(
              value: (true, option),
              checked: option == span,
              child: Text(widthName(option)),
            ),
          if (rows != null) ...[
            const PopupMenuDivider(),
            label(l10n.cardHeight),
            for (final (index, option) in cardRowPresets.indexed)
              CheckedPopupMenuItem(
                value: (false, option),
                checked: option == rows,
                child: Text(heightName(index)),
              ),
          ],
        ],
      ),
    );
  }
}
