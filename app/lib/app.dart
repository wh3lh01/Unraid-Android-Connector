import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'features/disk_screen.dart';
import 'features/format.dart';
import 'features/docker_screens.dart';
import 'features/lock_screen.dart';
import 'features/pair_screen.dart';
import 'features/server_screen.dart';
import 'features/servers_screen.dart';
import 'features/vm_screens.dart';
import 'l10n/l10n.dart';

class UnraidApp extends StatefulWidget {
  const UnraidApp({this.locale, super.key});

  /// The phone's language when null; tests pin one.
  final Locale? locale;

  @override
  State<UnraidApp> createState() => _UnraidAppState();
}

class _UnraidAppState extends State<UnraidApp> {
  final _router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const ServersScreen()),
      GoRoute(path: '/pair', builder: (_, _) => const PairScreen()),
      GoRoute(
        path: '/servers/:id',
        builder: (_, state) => ServerScreen(id: state.pathParameters['id']!),
        routes: [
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
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Unraid',
    theme: ThemeData(colorSchemeSeed: Colors.deepOrange),
    darkTheme: ThemeData(colorSchemeSeed: Colors.deepOrange, brightness: Brightness.dark),
    routerConfig: _router,
    locale: widget.locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    onGenerateTitle: (context) {
      formatLanguage = Localizations.localeOf(context).languageCode;
      return 'Unraid';
    },
    builder: (context, child) {
      formatLanguage = Localizations.localeOf(context).languageCode;
      return LockGate(child: child!);
    },
  );
}
