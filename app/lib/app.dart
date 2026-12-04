import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/preferences.dart';
import 'core/screen.dart';
import 'features/appearance_screen.dart';
import 'features/disk_screen.dart';
import 'features/format.dart';
import 'features/docker_screens.dart';
import 'features/full_dashboard.dart';
import 'features/full_lists.dart';
import 'features/full_screen.dart';
import 'features/ui.dart';
import 'features/lock_screen.dart';
import 'features/notifications_screen.dart';
import 'features/pair_screen.dart';
import 'features/resources_tab.dart';
import 'features/server_screen.dart';
import 'features/servers_screen.dart';
import 'features/vm_screens.dart';
import 'l10n/l10n.dart';

const appName = 'Unraid Pilot & Dashboard';

class UnraidApp extends ConsumerStatefulWidget {
  const UnraidApp({this.locale, super.key});

  /// The phone's language when null; tests pin one.
  final Locale? locale;

  @override
  ConsumerState<UnraidApp> createState() => _UnraidAppState();
}

class _UnraidAppState extends ConsumerState<UnraidApp> {
  final _router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const ServersScreen()),
      GoRoute(path: '/pair', builder: (_, _) => const PairScreen()),
      GoRoute(path: '/appearance', builder: (_, _) => const AppearanceScreen()),
      GoRoute(
        path: '/servers/:id',
        builder: (_, state) => ServerScreen(id: state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'full',
            builder: (_, state) {
              final id = state.pathParameters['id']!;
              final rotated = state.uri.queryParameters['rotated'] == '1';
              return FullScreenPager(
                initial:
                    FullView.values.asNameMap()[state.uri.queryParameters['view']] ??
                    FullView.dashboard,
                openedByRotation: rotated,
                page: (view) => switch (view) {
                  FullView.dashboard => FullDashboardScreen(serverId: id),
                  FullView.resources => ResourcesFullScreen(serverId: id),
                  FullView.docker => DockerFullScreen(serverId: id),
                  FullView.vms => VmsFullScreen(serverId: id),
                },
              );
            },
          ),
          GoRoute(
            path: 'notifications',
            builder: (_, state) => NotificationsScreen(serverId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'disks/:slot',
            builder: (_, state) => DiskScreen(
              serverId: state.pathParameters['id']!,
              slot: state.pathParameters['slot']!,
            ),
          ),
          GoRoute(
            path: 'containers/:name',
            builder: (_, state) => ContainerScreen(
              serverId: state.pathParameters['id']!,
              name: state.pathParameters['name']!,
            ),
            routes: [
              GoRoute(
                path: 'logs',
                builder: (_, state) => ContainerLogsScreen(
                  serverId: state.pathParameters['id']!,
                  name: state.pathParameters['name']!,
                ),
              ),
            ],
          ),
          GoRoute(
            path: 'vms/:uuid',
            builder: (_, state) => VmScreen(
              serverId: state.pathParameters['id']!,
              uuid: state.pathParameters['uuid']!,
            ),
          ),
        ],
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider).value ?? const Preferences();
    final accent = ref.watch(systemAccentProvider).value;
    return MaterialApp.router(
      title: appName,
      theme: themeFor(prefs, Brightness.light, accent),
      darkTheme: themeFor(prefs, Brightness.dark, accent),
      themeMode: switch (prefs.mode) {
        AppMode.system => ThemeMode.system,
        AppMode.light => ThemeMode.light,
        AppMode.dark => ThemeMode.dark,
      },
      routerConfig: _router,
      locale: widget.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      onGenerateTitle: (context) {
        formatLanguage = Localizations.localeOf(context).languageCode;
        return appName;
      },
      builder: (context, child) {
        formatLanguage = Localizations.localeOf(context).languageCode;
        // The lock screen sits over the pages, so it needs a backdrop too.
        return AppBackdrop(child: LockGate(child: child!));
      },
    );
  }
}
