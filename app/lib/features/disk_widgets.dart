import 'package:material_ui/material_ui.dart';

import '../core/monitoring.dart';
import '../l10n/l10n.dart';
import 'format.dart';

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
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final filesystem = disk.filesystem;
    final problems = [
      if (!disk.isHealthy) disk.status ?? '',
      if ((disk.errors ?? 0) > 0) l10n.errorCount(disk.errors!),
    ];
    return ListTile(
      onTap: onTap,
      leading: Icon(
        disk.spunDown
            ? Icons.bedtime_outlined
            : disk.rotational == false
            ? Icons.memory
            : Icons.album_outlined,
        color: problems.isEmpty ? null : colors.error,
      ),
      title: Row(
        children: [
          Expanded(child: Text(disk.slot)),
          if (disk.spunDown)
            Text(l10n.spunDown, style: Theme.of(context).textTheme.bodySmall)
          else if (disk.temperatureCelsius != null)
            Text(
              '${disk.temperatureCelsius} °C',
              style: TextStyle(color: temperatureColor(colors, disk.temperatureCelsius)),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              ?disk.device,
              if (disk.sizeBytes != null) formatBytes(disk.sizeBytes!),
              // A pool's filesystem can be far larger than its first device.
              if (filesystem != null)
                l10n.freeOf(formatBytes(filesystem.freeBytes), formatBytes(filesystem.sizeBytes)),
            ].join(' · '),
          ),
          if (problems.isNotEmpty)
            Text(problems.join(' · '), style: TextStyle(color: colors.error)),
          if (filesystem != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: filesystem.usedFraction.clamp(0, 1),
                color: filesystem.usedFraction >= 0.9 ? colors.error : null,
              ),
            ),
        ],
      ),
    );
  }
}
