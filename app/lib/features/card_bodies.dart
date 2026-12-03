import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/dashboard.dart';
import '../core/monitoring.dart';
import 'format.dart';
import 'ui.dart';

TextStyle cardCaption(BuildContext context) =>
    TextStyle(fontSize: 12, color: Palette.of(context).muted, fontFeatures: tabular);

/// Room for two lines of [cardCaption].
const _captionHeight = 34.0;

/// A chart lower than this says nothing.
const _shortestChart = 32.0;

/// A gauge with its caption and recent history, arranged for whatever room
/// the card has: wider than tall, the gauge beside the caption and chart;
/// taller than wide, above them. The chart grows with the card and is left
/// out only where it would be too small to read; in a very short card the
/// figure and caption share one line.
class FigureBody extends StatelessWidget {
  const FigureBody({
    required this.fraction,
    required this.value,
    required this.color,
    this.caption,
    this.chart,
    super.key,
  });

  final double? fraction;
  final String value;
  final Color color;
  final String? caption;
  final Widget? chart;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final p = Palette.of(context);
      final d = Design.of(context);
      final width = box.maxWidth;
      final height = box.maxHeight;
      final shown = p.level(fraction ?? 0, base: color);
      Text captionText(TextAlign align, int lines) => Text(
        caption!,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
        style: cardCaption(context),
      );

      if (height < 56) {
        return Row(
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: d.figure(p, 22).copyWith(color: shown)),
              ),
            ),
            if (caption != null) ...[
              const SizedBox(width: 10),
              Expanded(child: captionText(TextAlign.start, 1)),
            ],
          ],
        );
      }

      final gauge = Gauge(fraction: fraction, label: value, color: shown);
      if (width >= height * 1.3) {
        // A ring is square; the bar styles take a share of the width.
        final gaugeWidth = d.roundGauge ? math.min(height, width * 0.42) : width * 0.45;
        final textRoom = caption == null ? 0.0 : _captionHeight + 8;
        final withChart =
            chart != null && height - textRoom >= _shortestChart && width - gaugeWidth - 14 >= 60;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: gaugeWidth, child: gauge),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (caption != null) captionText(TextAlign.start, 2),
                  if (withChart) ...[
                    if (caption != null) const SizedBox(height: 8),
                    Expanded(child: chart!),
                  ],
                ],
              ),
            ),
          ],
        );
      }

      final free = height - (caption == null ? 0 : _captionHeight + 6);
      final chartHeight = (free * 0.38).clamp(_shortestChart, 200.0);
      final withChart = chart != null && free - chartHeight - 8 >= 48;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: gauge),
          if (caption != null) ...[const SizedBox(height: 6), captionText(TextAlign.center, 2)],
          if (withChart) ...[
            const SizedBox(height: 8),
            SizedBox(height: chartHeight, child: chart),
          ],
        ],
      );
    },
  );
}

String _rate(int? bytesPerSecond) => bytesPerSecond == null ? '…' : formatBitRate(bytesPerSecond);

int? _total(Iterable<int?> values) {
  final known = values.whereType<int>();
  return known.isEmpty ? null : known.fold<int>(0, (sum, value) => sum + value);
}

/// What a minimized network card shows: everything coming in.
Widget networkSummary(BuildContext context, SystemSnapshot system) => Pill(
  '↓ ${_rate(_total(system.network.map((link) => link.rxBytesPerSecond)))}',
  color: Palette.of(context).accent2,
);

/// The traffic in and out over every link, each link's own where there are
/// several and room for them, and the history of both directions filling
/// the rest of the card.
class NetworkBody extends StatelessWidget {
  const NetworkBody({required this.system, required this.history, super.key});

  final SystemSnapshot system;
  final SystemHistory history;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final p = Palette.of(context);
      final d = Design.of(context);
      final links = system.network;
      final width = box.maxWidth;
      final height = box.maxHeight;
      final figure = d.figure(p, 20);
      Widget rate(IconData icon, Color color, int? value) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 4),
          Text(_rate(value), style: figure),
        ],
      );
      final down = rate(Icons.south, p.accent2, _total(links.map((link) => link.rxBytesPerSecond)));
      final up = rate(Icons.north, p.accent3, _total(links.map((link) => link.txBytesPerSecond)));
      final wide = width >= 260;
      final totalsHeight = wide ? 30.0 : 58.0;
      final totals = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: wide
            ? Row(mainAxisSize: MainAxisSize.min, children: [down, const SizedBox(width: 18), up])
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [down, const SizedBox(height: 2), up],
              ),
      );
      if (!height.isFinite || height < totalsHeight) {
        return SizedBox(height: math.min(totalsHeight, height), child: totals);
      }

      // The chart comes before each link's figures.
      const linkHeight = 20.0;
      final linksHeight = links.length > 1 ? links.length * linkHeight + 4 : 0.0;
      final left = height - totalsHeight - 8;
      final withLinks = linksHeight > 0 && left - linksHeight >= 48;
      final withChart = left - (withLinks ? linksHeight : 0) >= _shortestChart;
      final caption = cardCaption(context);
      final chart = Sparkline(
        lines: [(history.rx, p.accent2), (history.tx, p.accent3)],
        capacity: SystemHistory.length,
      );
      // Too low for the chart beneath: beside the figures, where it is wide.
      if (!withChart && width >= 150 && height >= 44) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: width * 0.5,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [down, const SizedBox(height: 2), up],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: chart),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: totalsHeight, child: totals),
          if (withLinks) ...[
            const SizedBox(height: 4),
            for (final link in links)
              SizedBox(
                height: linkHeight,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        link.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: caption,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          '↓ ${_rate(link.rxBytesPerSecond)}  ↑ ${_rate(link.txBytesPerSecond)}',
                          style: caption,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (withChart) ...[const SizedBox(height: 8), Expanded(child: chart)],
        ],
      );
    },
  );
}
