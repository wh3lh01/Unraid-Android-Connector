import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/monitoring.dart';
import '../core/server_info.dart';
import '../l10n/l10n.dart';
import 'format.dart';
import 'server_screen.dart';
import 'ui.dart';

Color importanceColor(Palette p, Importance importance) => switch (importance) {
  Importance.alert => p.red,
  Importance.warning => p.amber,
  _ => p.accent,
};

IconData importanceIcon(Importance importance) => switch (importance) {
  Importance.alert => Icons.error_outline,
  Importance.warning => Icons.warning_amber,
  _ => Icons.info_outline,
};

String importanceLabel(AppLocalizations l10n, Importance importance) => switch (importance) {
  Importance.alert => l10n.importanceAlert,
  Importance.warning => l10n.importanceWarning,
  _ => l10n.importanceNormal,
};

/// The bell in a server's top bar: how many notifications are unread,
/// coloured by the most serious of them.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final notifications = ref.watch(notificationsProvider(serverId)).value?.notifications;
    final unread = notifications?.unread.length ?? 0;
    final worst = notifications?.worstUnread;
    return IconButton(
      tooltip: l10n.unreadCount(unread),
      onPressed: () => context.push('/servers/$serverId/notifications'),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        backgroundColor: worst == null ? null : importanceColor(p, worst),
        textColor: worst == Importance.warning ? Colors.black : Colors.white,
        child: Icon(unread > 0 ? Icons.notifications : Icons.notifications_none),
      ),
    );
  }
}

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  var _archived = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = widget.serverId;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notifications)),
      body: liveBody(
        ref.watch(notificationsProvider(id)),
        onRetry: () => ref.invalidate(notificationsProvider(id)),
        builder: (view) {
          if (!view.available) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.notificationsNeedAgent, textAlign: TextAlign.center),
              ),
            );
          }
          final notifications = view.notifications;
          if (notifications == null) return const Center(child: CircularProgressIndicator());
          final shown = _archived ? notifications.archived : notifications.unread;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              if (!view.connected) const ReconnectingBanner(),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text('${l10n.notificationsUnread} (${notifications.unread.length})'),
                  ),
                  ButtonSegment(value: true, label: Text(l10n.notificationsArchived)),
                ],
                selected: {_archived},
                onSelectionChanged: (selected) => setState(() => _archived = selected.first),
              ),
              const SizedBox(height: 8),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(l10n.noNotifications, textAlign: TextAlign.center),
                )
              else
                for (final notification in shown) NotificationCard(notification),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  l10n.notificationsHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.of(context).muted, fontSize: 12),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One notification; a tap shows the rest of what it says.
class NotificationCard extends StatelessWidget {
  const NotificationCard(this.notification, {super.key});

  final ServerNotification notification;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = context.l10n;
    final color = importanceColor(p, notification.importance);
    final when = notification.timestamp;
    final title = notification.subject.isNotEmpty ? notification.subject : notification.event;
    return StyledCard(
      onTap: () => _details(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(importanceIcon(notification.importance), color: color, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (notification.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      notification.description,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    [
                      importanceLabel(l10n, notification.importance),
                      if (notification.event.isNotEmpty && notification.event != title)
                        notification.event,
                      if (when != null) formatDateTime(when),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color, fontSize: 12, fontFeatures: tabular),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _details(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final p = Palette.of(context);
      final l10n = context.l10n;
      final when = notification.timestamp;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    importanceIcon(notification.importance),
                    color: importanceColor(p, notification.importance),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      notification.event.isNotEmpty
                          ? notification.event
                          : importanceLabel(l10n, notification.importance),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SelectableText(
                notification.subject,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (notification.description.isNotEmpty) ...[
                const SizedBox(height: 10),
                SelectableText(notification.description),
              ],
              if (notification.message case final message?) ...[
                const SizedBox(height: 10),
                SelectableText(message, style: TextStyle(color: p.muted)),
              ],
              const SizedBox(height: 14),
              Text(
                [
                  importanceLabel(l10n, notification.importance),
                  if (when != null) formatDateTime(when),
                  if (notification.link case final link?) 'WebUI $link',
                ].join(' · '),
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    },
  );
}
