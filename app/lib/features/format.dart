/// Number and date formats for the app's language. Sizes use powers of 1000,
/// as the Unraid WebUI does.
library;

import 'package:intl/intl.dart';

/// Set by the app from the language it shows; Portuguese by default.
var formatLanguage = 'pt';

bool get _portuguese => formatLanguage == 'pt';

String formatDecimal(double value, int digits) {
  final text = value.toStringAsFixed(digits);
  return _portuguese ? text.replaceAll('.', ',') : text;
}

String _scaled(double value, List<String> units, {int base = 1000}) {
  var index = 0;
  while (value >= base && index < units.length - 1) {
    value /= base;
    index++;
  }
  final digits = value >= 100 || index == 0 ? 0 : 1;
  return '${formatDecimal(value, digits)} ${units[index]}';
}

String formatBytes(int bytes) =>
    _scaled(bytes.toDouble(), const ['B', 'kB', 'MB', 'GB', 'TB', 'PB']);

/// Memory in powers of 1024, as the WebUI dashboard shows RAM.
String formatMemory(int bytes) =>
    _scaled(bytes.toDouble(), const ['B', 'KiB', 'MiB', 'GiB', 'TiB'], base: 1024);

String formatByteRate(int bytesPerSecond) =>
    _scaled(bytesPerSecond.toDouble(), const ['B/s', 'kB/s', 'MB/s', 'GB/s']);

/// Network traffic in bits per second, like the WebUI dashboard.
String formatBitRate(int bytesPerSecond) =>
    _scaled(bytesPerSecond * 8.0, const ['bps', 'kbps', 'Mbps', 'Gbps']);

String formatPercent(double percent) => '${formatDecimal(percent, percent >= 10 ? 0 : 1)} %';

String formatDuration(Duration duration) {
  final days = duration.inDays;
  final hours = duration.inHours % 24;
  final minutes = duration.inMinutes % 60;
  if (days > 0) return '$days d $hours h';
  if (hours > 0) return '$hours h $minutes min';
  return '$minutes min';
}

String formatTime(DateTime moment) => DateFormat('HH:mm:ss').format(moment.toLocal());

String formatClock(DateTime moment) => DateFormat('HH:mm').format(moment.toLocal());

String formatDateTime(DateTime moment) =>
    DateFormat(_portuguese ? 'dd/MM/yyyy HH:mm' : 'yyyy-MM-dd HH:mm').format(moment.toLocal());
