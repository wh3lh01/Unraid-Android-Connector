import 'package:material_ui/material_ui.dart';

import '../core/monitoring.dart';
import '../l10n/l10n.dart';
import 'format.dart';
import 'ui.dart';

/// Unraid's default warning and critical disk temperatures.
const warmCelsius = 45;
const hotCelsius = 55;

/// Parity first, then the array, the pools and the boot device, as the WebUI.
List<(String, List<Disk>)> groupDisks(AppLocalizations l10n, List<Disk> disks) {
  final titles = {
    'Parity': l10n.groupParity,
    'Data': l10n.groupArray,
    'Cache': l10n.groupPools,
    'Flash': l10n.groupBoot,
  };
  return [
    for (final MapEntry(key: type, value: title) in titles.entries)
      if (disks.where((disk) => disk.type == type).toList() case final group when group.isNotEmpty)
        (title, group),
    if (disks.where((disk) => !titles.containsKey(disk.type)).toList() case final rest
        when rest.isNotEmpty)
      (l10n.groupOther, rest),
  ];
}

Color? temperatureColor(ColorScheme colors, int? celsius) => switch (celsius) {
  null => null,
  >= hotCelsius => colors.error,
  >= warmCelsius => colors.tertiary,
  _ => null,
};

class DiskTile extends StatelessWidget {
  const DiskTile({required this.disk, this.onTap, super.key});

  final Disk disk;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final filesystem = disk.filesystem;
    final problems = [
      if (!disk.isHealthy) disk.status ?? '',
      if ((disk.errors ?? 0) > 0) l10n.errorCount(disk.errors!),
    ];
    final accent = problems.isNotEmpty
        ? p.red
        : disk.spunDown
        ? p.muted
        : p.green;
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          disk.spunDown
              ? Icons.bedtime_outlined
              : disk.rotational == false
              ? Icons.memory
              : Icons.album_outlined,
          color: accent,
          size: 22,
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(disk.slot, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          if (disk.spunDown)
            Text(l10n.spunDown, style: TextStyle(fontSize: 12, color: p.muted))
          else if (disk.temperatureCelsius != null)
            Pill(
              '${disk.temperatureCelsius} °C',
              color: temperatureColor(colors, disk.temperatureCelsius) ?? p.green,
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 2),
          Text(
            [
              ?disk.device,
              if (disk.sizeBytes != null) formatBytes(disk.sizeBytes!),
              // A pool's filesystem can be far larger than its first device.
              if (filesystem != null)
                l10n.freeOf(formatBytes(filesystem.freeBytes), formatBytes(filesystem.sizeBytes)),
            ].join(' · '),
            style: TextStyle(color: p.muted, fontSize: 13),
          ),
          if (problems.isNotEmpty)
            Text(problems.join(' · '), style: TextStyle(color: colors.error)),
          if (filesystem != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Bar(fraction: filesystem.usedFraction),
            ),
        ],
      ),
    );
  }
}
