import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AlertDialog, CheckedPopupMenuItem, FilledButton, Icons, Scaffold;
import 'package:flutter_test/flutter_test.dart';
import 'package:unraid_app/app.dart';
import 'package:unraid_app/core/agent_client.dart';
import 'package:unraid_app/core/app_lock.dart';
import 'package:unraid_app/core/containers.dart';
import 'package:unraid_app/core/docker.dart';
import 'package:unraid_app/core/vms.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/monitoring.dart';
import 'package:unraid_app/core/overview.dart';
import 'package:unraid_app/core/pinned_http.dart';
import 'package:unraid_app/core/preferences.dart';
import 'package:unraid_app/features/ui.dart' show Design, Gauge, Palette, Panel;
import 'package:unraid_app/core/screen.dart';
import 'package:unraid_app/core/server_info.dart';
import 'package:unraid_app/core/server_profile.dart';
import 'package:unraid_app/core/servers.dart';

class _MemoryStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _FakeOwner implements OwnerCheck {
  bool accepts = true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> verify(String reason) async => accepts;
}

ServerProfile _server(String id, String url, {Role role = Role.viewer}) => ServerProfile(
  id: id,
  name: 'Server $id',
  url: Uri.parse(url),
  fingerprint: 'a' * 64,
  role: role,
  token: 'token-$id',
);

const _gib = 1024 * 1024 * 1024;

Dashboard sampleDashboard({bool connected = true}) => Dashboard(
  connected: connected,
  capabilities: Capabilities.fromJson({
    'agentVersion': '0.2.0',
    'features': [
      {'id': 'system', 'available': true},
      {'id': 'array', 'available': true},
      {'id': 'disks', 'available': true},
      {'id': 'hardware', 'available': true},
      {'id': 'notifications', 'available': true},
    ],
  }),
  system: SystemSnapshot.fromJson({
    'uptimeSeconds': 90061,
    'cpu': {
      'cores': 8,
      'usagePercent': 12.5,
      'threads': [10, 20, 30, 40, 50, 60, 70, 95],
      'mhz': 4100,
    },
    'memory': {
      'totalBytes': 64 * _gib,
      'availableBytes': 48 * _gib,
      'usedBytes': 16 * _gib,
      'freeBytes': 30 * _gib,
      'cacheBytes': 10 * _gib,
      'zfsBytes': 8 * _gib,
      'dockerBytes': 6 * _gib,
      'vmsBytes': 4 * _gib,
    },
    'temperatures': [
      {'chip': 'coretemp', 'kind': 'cpu', 'label': 'Package id 0', 'celsius': 61.5},
      {'chip': 'coretemp', 'kind': 'cpu', 'label': 'Core 0', 'celsius': 58},
      {'chip': 'nct6798', 'kind': 'board', 'label': 'SYSTIN', 'celsius': 34},
    ],
    'load': {'one': 1.5, 'five': 1.25, 'fifteen': 1},
    'network': [
      {'name': 'eth0', 'rxBytesPerSecond': 1250000, 'txBytesPerSecond': 125000},
    ],
  }),
  array: ArrayStatus.fromJson({
    'version': '7.2.4',
    'mdState': 'STARTED',
    'parity': {
      'action': 'check P',
      'status': 'paused',
      'positionBytes': 1,
      'sizeBytes': 16,
      'progressPercent': 6.3,
      'speedBytesPerSecond': null,
      'remainingSeconds': null,
    },
    'lastParityCheck': {'startedAt': null, 'finishedAt': null, 'errors': null, 'exitCode': null},
  }),
  disks: [
    for (final (slot, type, device, temp, spunDown) in [
      ('parity', 'Parity', 'sdh', 49, false),
      ('disk1', 'Data', 'sdi', 58, false),
      ('disk2', 'Data', 'sdj', null, true),
      ('cache', 'Cache', 'nvme0n1', 37, false),
    ])
      Disk.fromJson({
        'slot': slot,
        'id': 'EXAMPLE_$slot',
        'device': device,
        'type': type,
        'status': 'DISK_OK',
        'transport': 'ata',
        'rotational': type != 'Cache',
        'sizeBytes': 4000000000000,
        'spunDown': spunDown,
        'temperatureCelsius': temp,
        'errors': 0,
        'filesystem': type == 'Parity'
            ? null
            : {
                'type': 'xfs',
                'status': 'Mounted',
                'sizeBytes': 4000000000000,
                'usedBytes': 3800000000000,
                'freeBytes': 200000000000,
              },
      }),
  ],
);

Hardware sampleHardware() => Hardware.fromJson({
  'name': 'Tower',
  'unraidVersion': '7.2.4',
  'kernel': '6.12.24-Unraid',
  'cpu': {
    'model': 'Intel Core i7-10700',
    'sockets': 1,
    'cores': 4,
    'threads': 8,
    'maxMhz': 4800,
    'minMhz': 800,
    'cacheKiB': {'l1d': 32, 'l1i': 32, 'l2': 256, 'l3': 16384},
    'virtualization': 'VT-x',
    'iommu': true,
    'coreThreads': [
      [0, 4],
      [1, 5],
      [2, 6],
      [3, 7],
    ],
  },
  'system': {'vendor': null, 'name': null},
  'board': {
    'vendor': 'ASUSTeK',
    'name': 'PRIME Z490-P',
    'biosVersion': '2403',
    'biosDate': '03/02/2023',
  },
  'memory': {'totalBytes': 64 * _gib},
});

NotificationsView sampleNotifications() => NotificationsView(
  capabilities: sampleDashboard().capabilities,
  notifications: ServerNotifications.fromJson({
    'unread': [
      {
        'id': 'b.notify',
        'timestamp': '2026-12-03T10:00:00.000Z',
        'event': 'Unraid Disk 1 SMART health',
        'subject': 'Reallocated sector count is 9',
        'description': 'ST8000 (sdi)',
        'message': null,
        'importance': 'warning',
        'link': '/Main',
      },
      {
        'id': 'a.notify',
        'timestamp': '2026-12-03T09:00:00.000Z',
        'event': 'Unraid Status',
        'subject': 'Array health report [PASS]',
        'description': 'Array has 9 disks',
        'message': null,
        'importance': 'normal',
        'link': null,
      },
    ],
    'archived': [
      {
        'id': 'c.notify',
        'timestamp': '2026-12-01T09:00:00.000Z',
        'event': 'Unraid Parity check',
        'subject': 'Parity check finished (0 errors)',
        'description': 'Duration: 1 day',
        'message': 'Average speed: 180 MB/s',
        'importance': 'alert',
        'link': null,
      },
    ],
  }),
);

/// A one-pixel PNG, standing in for a VM icon.
final _png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
);

final _failingSmart = SmartReport.fromJson({
  'slot': 'disk1',
  'state': 'ok',
  'checkedAt': '2026-12-02T21:00:00.000Z',
  'passed': false,
  'exitCode': 24,
  'exitFlags': ['diskFailing', 'prefailAttributeFailing'],
  'temperatureCelsius': 58,
  'powerOnHours': 42011,
  'attributes': [
    {
      'id': 5,
      'name': 'Reallocated_Sector_Ct',
      'value': 1,
      'worst': 1,
      'threshold': 5,
      'raw': '3912',
      'failed': 'now',
    },
  ],
  'nvme': null,
});

void main() {
  test('servers survive a restart and pairing again replaces the old one', () async {
    final store = _MemoryStore();
    ProviderContainer open() {
      final container = ProviderContainer(
        overrides: [secretStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      return container;
    }

    final servers = open().read(serversProvider.notifier);
    await servers.add(_server('1', 'https://10.0.0.1:8750'));
    await servers.add(_server('2', 'https://10.0.0.2:8750'));
    await servers.add(_server('3', 'https://10.0.0.1:8750'));
    final reopened = await open().read(serversProvider.future);
    expect(reopened.map((server) => server.id), ['2', '3']);
    expect(reopened.last.token, 'token-3');
  });

  test('the look survives a restart and odd saved data falls back to defaults', () async {
    final store = _MemoryStore();
    ProviderContainer open() {
      final container = ProviderContainer(
        overrides: [secretStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      return container;
    }

    final first = open();
    await first.read(preferencesProvider.future);
    final notifier = first.read(preferencesProvider.notifier);
    await notifier.setStyle(AppStyle.terminal);
    await notifier.setColor(AppColor.forest);
    await notifier.setMode(AppMode.dark);
    await notifier.resize('cpu', span: 12, rows: 8);
    await notifier.resizeMany({'network': (span: 9, rows: 4), 'array': (span: null, rows: 40)});
    await notifier.toggleCollapsed('array');
    await notifier.toggleHidden('memory');
    await notifier.move('network', -2, ['cpu', 'memory', 'network', 'array']);
    expect(first.read(preferencesProvider).value!.refreshMs, 2000);
    await notifier.setRefresh(500);
    expect(() => notifier.setRefresh(700), throwsArgumentError);

    final reopened = await open().read(preferencesProvider.future);
    expect(reopened.style, AppStyle.terminal);
    expect(reopened.color, AppColor.forest);
    expect(reopened.mode, AppMode.dark);
    expect(reopened.refreshMs, 500);
    expect((reopened.spanOf('cpu'), reopened.rowsOf('cpu')), (12, 8));
    expect((reopened.spanOf('memory'), reopened.rowsOf('memory')), (6, 5));
    expect((reopened.spanOf('network'), reopened.rowsOf('network')), (9, 4));
    // Out of range, the nearest allowed.
    expect((reopened.spanOf('array'), reopened.rowsOf('array')), (12, maxCardRows));
    expect(reopened.collapsed('array'), isTrue);
    expect(reopened.collapsed('cpu'), isFalse);
    expect(reopened.hidden('memory'), isTrue);
    expect(reopened.arrange(['array', 'memory', 'cpu', 'network', 'disks:Data']), [
      'network',
      'cpu',
      'memory',
      'array',
      'disks:Data',
    ]);
    expect(reopened.navFloats, isFalse);
    expect(reopened.copyWith(style: AppStyle.glass).navFloats, isTrue);

    final third = open();
    await third.read(preferencesProvider.future);
    await third.read(preferencesProvider.notifier).resetDashboard();
    final reset = await open().read(preferencesProvider.future);
    expect(
      (reset.style, reset.spanOf('cpu'), reset.hidden('memory')),
      (AppStyle.terminal, 6, false),
    );

    // What builds before 0.8 saved.
    store.values['preferences'] = '{"theme":"light","cards":{"cpu":{"size":"large"}}}';
    final old = await open().read(preferencesProvider.future);
    expect((old.mode, old.color, old.style), (AppMode.light, AppColor.midnight, AppStyle.classic));
    expect((old.spanOf('cpu'), old.rowsOf('cpu')), (12, 8));

    store.values['preferences'] =
        '{"style":"neon","refreshMs":700,'
        '"cards":{"cpu":{"span":1,"height":9},"memory":{"span":5,"height":1},"x":3}}';
    final odd = await open().read(preferencesProvider.future);
    expect((odd.style, odd.refreshMs), (AppStyle.classic, 2000));
    expect((odd.spanOf('cpu'), odd.rowsOf('cpu')), (6, 5));
    // Early 0.8 builds saved a height of 1 to 3.
    expect((odd.spanOf('memory'), odd.rowsOf('memory')), (5, 3));

    store.values['preferences'] = 'not json';
    expect((await open().read(preferencesProvider.future)).style, AppStyle.classic);
  });

  test('the dashboard applies live messages and ignores unknown ones', () {
    final empty = Dashboard(capabilities: sampleDashboard().capabilities);
    final next = empty.apply({
      'type': 'disks',
      'data': [
        {'slot': 'disk1', 'id': 'X', 'spunDown': true},
      ],
    });
    expect(next.disks!.single.spunDown, isTrue);
    expect(identical(next.apply({'type': 'hello'}), next), isTrue);
    expect(identical(next.apply('garbage'), next), isTrue);
  });

  SystemSnapshot reading(int cpu) => SystemSnapshot.fromJson({
    'uptimeSeconds': 60,
    'cpu': {'cores': 4, 'usagePercent': cpu},
    'memory': {'totalBytes': 100, 'usedBytes': 25},
    'load': {'one': 0, 'five': 0, 'fifteen': 0},
    'network': [
      {'name': 'eth0', 'rxBytesPerSecond': 10, 'txBytesPerSecond': 5},
      {'name': 'eth1', 'rxBytesPerSecond': 1, 'txBytesPerSecond': null},
    ],
  });

  test('the chart history outlives the screens and counts each reading once', () {
    var now = DateTime(2026);
    final container = ProviderContainer(overrides: [clockProvider.overrideWithValue(() => now)]);
    addTearDown(container.dispose);
    final history = container.read(systemHistoryProvider('1').notifier);

    for (var cpu = 0; cpu < SystemHistory.length + 5; cpu++) {
      now = now.add(const Duration(seconds: 2));
      history.record(reading(cpu));
      // The same reading again from a second open channel.
      history.record(reading(cpu));
    }
    final kept = container.read(systemHistoryProvider('1'));
    expect(kept.cpu.length, SystemHistory.length);
    expect(kept.cpu.last, SystemHistory.length + 4);
    expect(kept.cpu[kept.cpu.length - 2], SystemHistory.length + 3);
    expect(kept.memory.last, 0.25);
    expect((kept.rx.last, kept.tx.last), (11, 5));
    expect(container.read(systemHistoryProvider('2')).cpu, isEmpty);
  });

  test('the overview feeds every part from one channel', () {
    final capabilities = Capabilities.fromJson({
      'agentVersion': '0.7.0',
      'features': [
        for (final id in ['system', 'docker', 'vms']) {'id': id, 'available': true},
      ],
    });
    var overview = Overview.reconnected(capabilities, null);
    expect(overview.topics, ['system', 'containers', 'containerStats', 'vms', 'vmStats']);

    overview = overview.apply({
      'type': 'system',
      'data': {
        'uptimeSeconds': 60,
        'cpu': {'cores': 4, 'usagePercent': 7},
        'memory': {'totalBytes': 100, 'usedBytes': 25},
        'load': {'one': 0, 'five': 0, 'fifteen': 0},
        'network': <Object>[],
      },
    });
    expect(overview.dashboard.system!.cpuPercent, 7);

    overview = overview.apply({
      'type': 'containers',
      'data': [_containerJson('a', 'running')],
    });
    expect(overview.docker.containers!.single.name, 'a');
    expect(identical(overview.apply({'type': 'hello'}), overview), isTrue);

    final again = Overview.reconnected(capabilities, overview.disconnected());
    expect(again.connected, isTrue);
    expect(again.dashboard.system!.cpuPercent, 7);
    expect(again.docker.containers!.single.name, 'a');
  });

  test('only errors reconnecting cannot fix are final', () {
    expect(isFinal(const PinMismatchException()), isTrue);
    expect(isFinal(const AgentException(401)), isTrue);
    expect(isFinal(const AgentException(503)), isFalse);
    expect(isFinal(const SocketExceptionStub()), isFalse);
  });

  group('app', () {
    late _FakeOwner owner;
    late DateTime now;

    Future<void> open(
      WidgetTester tester, {
      bool accepts = true,
      Stream<Dashboard> Function()? dashboard,
      Stream<DockerView> Function()? docker,
      Stream<VmView> Function()? vms,
      SmartReport? smart,
      Role role = Role.viewer,
      Locale locale = const Locale('pt'),
      Preferences? prefs,
    }) async {
      owner = _FakeOwner()..accepts = accepts;
      now = DateTime(2026);
      final store = _MemoryStore();
      if (prefs != null) store.values['preferences'] = jsonEncode(prefs.toJson());
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          secretStoreProvider.overrideWithValue(store),
          ownerCheckProvider.overrideWithValue(owner),
          clockProvider.overrideWithValue(() => now),
          dashboardProvider.overrideWith(
            (_, _) => dashboard?.call() ?? Stream.error(const PinMismatchException()),
          ),
          smartProvider.overrideWith((_, _) async => smart ?? _failingSmart),
          dockerProvider.overrideWith(
            (_, _) => docker?.call() ?? Stream.error(const AgentException(503)),
          ),
          containerLogsProvider.overrideWith((_, _) async => _sampleLogs),
          vmsProvider.overrideWith(
            (_, _) => vms?.call() ?? Stream.error(const AgentException(503)),
          ),
          overviewProvider.overrideWith(
            (_, _) => Stream.value(
              Overview(dashboard: sampleDashboard(), docker: sampleDocker(), vms: sampleVms()),
            ),
          ),
          hardwareProvider.overrideWith((_, _) async => sampleHardware()),
          notificationsProvider.overrideWith((_, _) => Stream.value(sampleNotifications())),
          vmIconProvider.overrideWith((_, _) async => _png),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(serversProvider.notifier)
          .add(_server('1', 'https://10.0.0.1:8750', role: role));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: UnraidApp(locale: locale),
        ),
      );
    }

    Future<void> leaveFor(WidgetTester tester, Duration away) async {
      final binding = tester.binding;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      now = now.add(away);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('starts locked and shows nothing until the owner is verified', (tester) async {
      await open(tester, accepts: false);
      await tester.pumpAndSettle();
      expect(find.text('Desbloquear'), findsOneWidget);
      expect(find.text('Server 1'), findsNothing);

      owner.accepts = true;
      await tester.tap(find.text('Desbloquear'));
      await tester.pumpAndSettle();
      expect(find.text('Server 1'), findsOneWidget);
    });

    testWidgets('locks again only after the grace period', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      expect(find.text('Server 1'), findsOneWidget);

      owner.accepts = false;
      await leaveFor(tester, const Duration(seconds: 59));
      expect(find.text('Server 1'), findsOneWidget);
      await leaveFor(tester, const Duration(seconds: 60));
      expect(find.text('Server 1'), findsNothing);
    });

    testWidgets('a clock moved back locks', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      owner.accepts = false;
      await leaveFor(tester, const Duration(seconds: -1));
      expect(find.text('Server 1'), findsNothing);
    });

    testWidgets('a changed certificate shows the warning and no data', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('o certificado deste servidor mudou'), findsOneWidget);
      expect(find.text('13 %'), findsNothing);
    });

    testWidgets('a revoked device is told so, with a way to retry', (tester) async {
      await open(tester, dashboard: () => Stream.error(const AgentException(401)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('revogado'), findsOneWidget);
      expect(find.text('Tentar de novo'), findsOneWidget);
    });

    testWidgets('the dashboard shows system, array and disks', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();

      expect(find.text('13 %'), findsOneWidget);
      expect(find.text('16,0 GiB de 64,0 GiB'), findsOneWidget);
      expect(find.textContaining('Ligado há 1 d 1 h'), findsOneWidget);
      expect(find.text('10,0 Mbps'), findsOneWidget);
      expect(find.text('1,0 Mbps'), findsOneWidget);
      expect(find.text('Iniciado'), findsOneWidget);
      expect(find.text('Verificação de paridade (pausada)'), findsOneWidget);
      expect(find.text('6,3 %'), findsOneWidget);
      for (final title in ['Paridade', 'Discos do array', 'Pools']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('em repouso'), findsOneWidget);
      expect(find.text('58 °C'), findsOneWidget);
      expect(find.textContaining('200 GB livres de 4,0 TB'), findsWidgets);
      expect(find.text('Agente 0.2.0 · Unraid 7.2.4'), findsOneWidget);
    });

    testWidgets('cards are resized by dragging or a menu, reordered, hidden and minimized', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 6000);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();

      Size panelOf(String text) =>
          tester.getSize(find.ancestor(of: find.text(text), matching: find.byType(Panel)).first);
      double cpuWidth() => panelOf('13 %').width;
      final half = cpuWidth();
      final low = panelOf('13 %').height;
      expect(find.byType(Gauge), findsNWidgets(2));

      await tester.tap(find.byTooltip('Personalizar painel'));
      await tester.pumpAndSettle();
      // Dragging the corner down makes the whole row taller, following the
      // finger: two rows of the grid.
      await tester.drag(find.byTooltip('Redimensionar').first, const Offset(0, 96));
      await tester.pumpAndSettle();
      expect(panelOf('13 %').height, moreOrLessEquals(low + 2 * boardRowHeight, epsilon: 1));
      expect(panelOf('Memória').height, panelOf('13 %').height);
      // On a phone the memory beside it cannot narrow, so the CPU, widened,
      // takes the row on its own.
      await tester.drag(find.byTooltip('Redimensionar').first, const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(cpuWidth(), greaterThan(half * 1.8));

      // The menu puts it back to half.
      await tester.tap(find.byTooltip('Tamanho do card').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<(bool, int)>, '½'));
      await tester.pumpAndSettle();
      expect(cpuWidth(), moreOrLessEquals(half, epsilon: 1));

      // Memory hidden, the network moved to the front.
      await tester.tap(find.byTooltip('Ocultar').at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mover para antes').at(2));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mover para antes').at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Concluir'));
      await tester.pumpAndSettle();
      expect(find.byType(Gauge), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Rede')).dy,
        lessThan(tester.getTopLeft(find.text('13 %')).dy),
      );

      // Minimizing works outside editing: the network, then the CPU.
      await tester.tap(find.byTooltip('Minimizar').at(1));
      await tester.pumpAndSettle();
      expect(find.byType(Gauge), findsNothing);
      // Its figure stays in the heading.
      expect(find.text('13 %'), findsOneWidget);

      // Then the array: network, array.
      await tester.tap(find.byTooltip('Minimizar').at(1));
      await tester.pumpAndSettle();
      expect(find.text('Verificação de paridade (pausada)'), findsNothing);
      expect(find.text('Iniciado'), findsOneWidget);

      await tester.tap(find.byTooltip('Expandir').first);
      await tester.pumpAndSettle();
      expect(find.byType(Gauge), findsOneWidget);
    });

    testWidgets('the appearance screen changes the style and colour at once', (tester) async {
      // Wide and tall enough for every style and option to be on screen.
      tester.view.physicalSize = const Size(3000, 6000);
      addTearDown(tester.view.reset);
      await open(tester);
      await tester.pumpAndSettle();
      BuildContext here() => tester.element(find.byType(Scaffold).last);
      expect(Design.of(here()).style, AppStyle.classic);

      await tester.tap(find.byTooltip('Configurações'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terminal'));
      await tester.pumpAndSettle();
      expect(Design.of(here()).style, AppStyle.terminal);

      await tester.tap(find.text('Floresta'));
      await tester.pumpAndSettle();
      final p = Palette.of(here());
      expect(p.accent, Palette.resolve(AppStyle.terminal, AppColor.forest, p.brightness).accent);

      await tester.tap(find.text('Escuro'));
      await tester.pumpAndSettle();
      expect(Palette.of(here()).brightness, Brightness.dark);

      await tester.tap(find.text('Barra de navegação flutuante'));
      await tester.pumpAndSettle();
      expect(Design.of(here()).floatingNav, isTrue);
    });

    // Every style, light and dark, on a phone, a tablet and the full screen,
    // with a few chosen sizes: nothing may overflow.
    for (final style in AppStyle.values) {
      for (final mode in [AppMode.light, AppMode.dark]) {
        testWidgets('the ${style.name} style in ${mode.name} fits every screen', (tester) async {
          final sized = mode == AppMode.dark;
          await open(
            tester,
            dashboard: () => Stream.value(sampleDashboard()),
            prefs: Preferences(
              style: style,
              mode: mode,
              density: sized ? AppDensity.compact : AppDensity.comfortable,
              cards: sized
                  ? const {
                      'cpu': CardLayout(span: 3, rows: 2),
                      'memory': CardLayout(span: 3, rows: 9),
                      'network': CardLayout(span: 4, rows: 9),
                      'array': CardLayout(span: 6),
                      'disks:Parity': CardLayout(span: 6, collapsed: true),
                      'full:cpu': CardLayout(span: 6, rows: 2),
                      'full:network': CardLayout(span: 5, rows: 2),
                      'full:docker': CardLayout(span: 12, rows: 9),
                      'full:disks': CardLayout(span: 3),
                    }
                  : const {},
            ),
          );
          addTearDown(tester.view.reset);
          for (final size in [const Size(1080, 2340), const Size(2400, 3600)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            if (find.text('Server 1').evaluate().isNotEmpty) {
              await tester.tap(find.text('Server 1'));
              await tester.pumpAndSettle();
            }
            expect(find.text('13 %'), findsOneWidget);
            await tester.tap(find.byTooltip('Personalizar painel'));
            await tester.pumpAndSettle();
            expect(find.byTooltip('Redimensionar'), findsWidgets);
            await tester.tap(find.byTooltip('Concluir'));
            await tester.pumpAndSettle();
            // The resources and the notifications fit as well.
            await tester.tap(find.byIcon(Icons.speed_outlined));
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(
              find.textContaining(RegExp('temperaturas', caseSensitive: false)),
              300,
              scrollable: find.byType(Scrollable).last,
            );
            await tester.tap(find.byTooltip('2 notificações não lidas'));
            await tester.pumpAndSettle();
            expect(find.text('Reallocated sector count is 9'), findsOneWidget);
            Navigator.of(tester.element(find.text('Reallocated sector count is 9'))).pop();
            await tester.pumpAndSettle();
            await tester.tap(find.byIcon(Icons.dashboard_outlined));
            await tester.pumpAndSettle();
          }

          tester.view.physicalSize = const Size(1080, 2340);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Painel em tela cheia'));
          await tester.pumpAndSettle();
          tester.view.physicalSize = const Size(2340, 1080);
          await tester.pumpAndSettle();
          // Tall rows scroll; the board's own list is the outermost one.
          await tester.scrollUntilVisible(
            find.text('nginx-proxy'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          // Arranging it lying down fits as well.
          await tester.tap(find.byTooltip('Personalizar painel'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('Redimensionar'), findsWidgets);
          await tester.tap(find.text('Concluir'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Sair da tela cheia'));
          await tester.pumpAndSettle();

          // Each tab's own full screen fits lying down: phones wide and short,
          // and a tablet.
          for (final (tab, shown) in [
            (Icons.speed_outlined, 'Intel Core i7-10700'),
            (Icons.widgets_outlined, 'nginx-proxy'),
            (Icons.computer_outlined, 'Home Server VM'),
          ]) {
            await tester.tap(find.byIcon(tab).last);
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Tela cheia'));
            await tester.pumpAndSettle();
            for (final size in [
              const Size(2340, 1080),
              const Size(1600, 720),
              const Size(2560, 1600),
            ]) {
              tester.view.physicalSize = size;
              await tester.pumpAndSettle();
              expect(find.textContaining(shown), findsWidgets);
            }
            await tester.tap(find.byTooltip('Sair da tela cheia'));
            await tester.pumpAndSettle();
            tester.view.physicalSize = const Size(2340, 1080);
            await tester.pumpAndSettle();
          }
        });
      }
    }
    testWidgets('the full-screen dashboard shows it all and keeps the screen on', (tester) async {
      final screen = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(ScreenAwake.channel, (call) async {
        if (call.method == 'keepOn') screen.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(ScreenAwake.channel, null));
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Painel em tela cheia'));
      await tester.pumpAndSettle();
      expect(find.text('13 %'), findsOneWidget);
      expect(find.text('Ao vivo'), findsOneWidget);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('nginx-proxy'), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('Home Server VM'), findsOneWidget);
      expect(find.text('58 °C'), findsOneWidget);
      expect(find.text('máx. 58 °C'), findsOneWidget);
      expect(screen, [true]);

      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pumpAndSettle();
      expect(screen, [true, false]);
      expect(find.byTooltip('Personalizar painel'), findsOneWidget);
    });

    testWidgets('lying down, a swipe goes from one full screen to the next', (tester) async {
      tester.view.physicalSize = const Size(2340, 1080);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Painel em tela cheia'));
      await tester.pumpAndSettle();
      Future<void> swipe(double dx) async {
        await tester.fling(find.byType(PageView), Offset(dx, 0), 1500);
        await tester.pumpAndSettle();
      }

      // The live pill, the clock and the buttons sit in the right-hand corner.
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(tester.getTopRight(find.text('Ao vivo')).dx, greaterThan(width * 0.6));
      expect(tester.getTopRight(find.byTooltip('Sair da tela cheia')).dx, greaterThan(width - 40));
      expect(find.byTooltip('Recursos'), findsOneWidget);

      // While the cards are being arranged the pages hold still.
      await tester.tap(find.byTooltip('Personalizar painel'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Recursos'), findsNothing);
      await swipe(-600);
      expect(find.byTooltip('Redimensionar'), findsWidgets);
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();

      await swipe(-600);
      expect(find.textContaining('Recursos · '), findsOneWidget);
      expect(find.text('Hardware'), findsOneWidget);
      await swipe(-600);
      expect(find.textContaining('Docker · '), findsOneWidget);
      await swipe(600);
      expect(find.textContaining('Recursos · '), findsOneWidget);
      // A dot goes straight to its page.
      await tester.tap(find.byTooltip('VMs'));
      await tester.pumpAndSettle();
      expect(find.textContaining('VMs · '), findsOneWidget);
      expect(find.text('Home Server VM'), findsOneWidget);

      // Closing it leaves the server on the tab of the page last shown.
      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsNothing);
      // That tab's button opens its own full screen again.
      await tester.tap(find.byTooltip('Tela cheia'));
      await tester.pumpAndSettle();
      expect(find.textContaining('VMs · '), findsOneWidget);
    });

    testWidgets('each tab opens its own full screen, the resources with the machine in full', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(2340, 1080);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.speed_outlined).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tela cheia'));
      await tester.pumpAndSettle();
      // The CPU, each thread, memory, the array, the machine and temperatures at once.
      expect(find.text('CPU 0 · 4'), findsOneWidget);
      expect(find.text('Cache ZFS'), findsOneWidget);
      expect(find.text('3 discos'), findsOneWidget);
      expect(find.text('Hardware'), findsOneWidget);
      expect(find.text('Package id 0'), findsOneWidget);
      // Details only this screen shows.
      expect(find.text('0,80 – 4,80 GHz'), findsOneWidget);
      expect(find.text('L1 32 KiB + 32 KiB · L2 256 KiB · L3 16 MiB'), findsOneWidget);
      expect(find.text('VT-x'), findsOneWidget);
      expect(find.text('Ativo'), findsOneWidget);
      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.widgets_outlined).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tela cheia'));
      await tester.pumpAndSettle();
      // Running ones as cards, the busiest first; the stopped one after them.
      expect(find.text('2/3'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('nginx-proxy')).dx,
        lessThan(tester.getTopLeft(find.text('plex')).dx),
      );
      expect(find.text('Parados (1)'), findsOneWidget);
      expect(find.text('backup-job'), findsOneWidget);
      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.computer_outlined).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tela cheia'));
      await tester.pumpAndSettle();
      // On and paused ones as cards with their icons; the one switched off apart.
      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('Home Server VM'), findsOneWidget);
      expect(find.text("debian's lab"), findsOneWidget);
      expect(find.text('Desligadas (1)'), findsOneWidget);
      expect(find.text('ZorinOS'), findsOneWidget);
      expect(find.text('4,0 GiB de 4,0 GiB'), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      await tester.tap(find.byTooltip('Sair da tela cheia'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Tela cheia'), findsOneWidget);
    });

    testWidgets('the full-screen board is arranged lying down, apart from the dashboard', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Painel em tela cheia'));
      await tester.pumpAndSettle();
      // A tablet lying down: room for three rows.
      tester.view.physicalSize = const Size(3000, 1800);
      await tester.pumpAndSettle();

      Size panelOf(String text) =>
          tester.getSize(find.ancestor(of: find.text(text), matching: find.byType(Panel)).first);
      final cpu = panelOf('13 %');
      final vms = panelOf('Home Server VM');
      expect(cpu.height, moreOrLessEquals(vms.height, epsilon: 1));

      await tester.tap(find.byTooltip('Personalizar painel'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Restaurar o painel'), findsOneWidget);
      // Dragging the CPU's corner to the right widens it, and the cards
      // beside it narrow to stay on the same row.
      final memory = panelOf('Memória');
      await tester.drag(find.byTooltip('Redimensionar').first, const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(panelOf('13 %').width, greaterThan(cpu.width * 1.5));
      expect(panelOf('Memória').width, lessThan(memory.width));
      expect(
        tester.getTopLeft(find.text('Memória')).dy,
        moreOrLessEquals(tester.getTopLeft(find.text('CPU')).dy, epsilon: 1),
      );

      // The VMs made tall from the menu: their row takes more of the height.
      await tester.tap(find.byTooltip('Tamanho do card').at(5));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<(bool, int)>, 'Alto'));
      await tester.pumpAndSettle();
      expect(panelOf('Home Server VM').height, greaterThan(panelOf('13 %').height * 1.3));

      // Docker hidden; it is gone once done.
      await tester.tap(find.byTooltip('Ocultar').at(4));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();
      expect(find.text('nginx-proxy'), findsNothing);
      expect(find.text('Home Server VM'), findsOneWidget);

      // The dashboard keeps its own layout.
      final prefs = ProviderScope.containerOf(tester.element(find.byType(Scaffold).last))
          .read(preferencesProvider)
          .value!;
      expect((prefs.spanOf('cpu'), prefs.hidden('full:docker')), (6, true));
      expect((prefs.spanOf('full:cpu'), prefs.spanOf('full:memory')), (5, 2));
      expect(prefs.rowsOf('full:docker'), cardRowPresets.last);

      // Restoring puts the board back as it was.
      await tester.tap(find.byTooltip('Personalizar painel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Restaurar o painel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();
      expect(find.text('nginx-proxy'), findsOneWidget);
      expect(panelOf('13 %').width, moreOrLessEquals(cpu.width, epsilon: 1));
    });

    testWidgets('turning the phone sideways opens it and upright closes it', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Sair da tela cheia'), findsNothing);

      tester.view.physicalSize = const Size(2340, 1080);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Sair da tela cheia'), findsOneWidget);
      expect(find.text('nginx-proxy'), findsOneWidget);

      tester.view.physicalSize = const Size(1080, 2340);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Sair da tela cheia'), findsNothing);
      expect(find.byTooltip('Personalizar painel'), findsOneWidget);
    });

    testWidgets('a dropped connection keeps the figures and says so', (tester) async {
      await open(tester, dashboard: () => Stream.value(sampleDashboard(connected: false)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('reconectando'), findsOneWidget);
      expect(find.text('13 %'), findsOneWidget);
    });

    testWidgets('SMART is read only when asked and a failing disk stands out', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      final controller = StreamController<Dashboard>();
      addTearDown(controller.close);
      await open(tester, dashboard: () => controller.stream);
      controller.add(sampleDashboard());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('disk1'));
      await tester.pumpAndSettle();

      expect(find.text('EXAMPLE_disk1'), findsOneWidget);
      expect(find.text('SMART: o disco está falhando'), findsNothing);
      await tester.tap(find.text('Ler SMART'));
      await tester.pumpAndSettle();
      expect(find.text('SMART: o disco está falhando'), findsOneWidget);
      expect(find.text('Reallocated Sector Ct'), findsOneWidget);
      expect(find.text('Abaixo do limite agora'), findsOneWidget);
    });

    testWidgets('a sleeping disk explains why SMART was not read', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      final skipped = SmartReport.fromJson({
        'state': 'skipped',
        'checkedAt': '2026-12-02T21:00:00.000Z',
        'passed': null,
        'exitCode': null,
        'exitFlags': <String>[],
        'attributes': <Object>[],
        'nvme': null,
      });
      await open(tester, dashboard: () => Stream.value(sampleDashboard()), smart: skipped);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('disk2'));
      await tester.pumpAndSettle();
      expect(find.textContaining('não vai acordá-lo'), findsOneWidget);
      await tester.tap(find.text('Ler SMART'));
      await tester.pumpAndSettle();
      expect(find.textContaining('não foi lido para não acordá-lo'), findsOneWidget);
    });

    Future<void> openDocker(WidgetTester tester, {Role role = Role.viewer}) async {
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      await open(
        tester,
        dashboard: () => Stream.value(sampleDashboard()),
        docker: () => Stream.value(sampleDocker()),
        role: role,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Docker'));
      await tester.pumpAndSettle();
    }

    testWidgets('the Docker tab lists containers with live use and filters them', (tester) async {
      await openDocker(tester);
      expect(find.text('2 de 3 rodando'), findsOneWidget);
      expect(find.text('Rodando (saudável) · CPU 25 % · 954 MiB'), findsOneWidget);
      expect(find.text('Parado'), findsOneWidget);
      // The dashboard's channel is closed while the Docker tab is open.
      expect(find.byTooltip('Personalizar painel'), findsNothing);

      await tester.tap(find.text('Parados'));
      await tester.pumpAndSettle();
      expect(find.text('backup-job'), findsOneWidget);
      expect(find.text('nginx-proxy'), findsNothing);
    });

    testWidgets('a viewer sees details but no actions or logs', (tester) async {
      await openDocker(tester);
      await tester.tap(find.text('nginx-proxy'));
      await tester.pumpAndSettle();
      expect(find.text('8080 → 80/tcp\n9000/tcp'), findsOneWidget);
      expect(find.text('Abrir WebUI (10.0.0.1:8080)'), findsOneWidget);
      expect(find.text('↓ 1,0 Mbps   ↑ 500 kbps'), findsOneWidget);
      expect(find.textContaining('só pode visualizar'), findsOneWidget);
      expect(find.text('Parar'), findsNothing);
      expect(find.text('Logs'), findsNothing);
    });

    testWidgets('an operator gets actions and the logs, stderr marked', (tester) async {
      await openDocker(tester, role: Role.operator);
      await tester.tap(find.text('nginx-proxy'));
      await tester.pumpAndSettle();
      expect(find.text('Reiniciar'), findsOneWidget);
      expect(find.text('Parar'), findsOneWidget);
      expect(find.text('Iniciar'), findsNothing);

      await tester.tap(find.text('Parar'));
      await tester.pumpAndSettle();
      expect(find.text('Parar nginx-proxy?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();
      expect(find.textContaining('started'), findsOneWidget);
      expect(find.textContaining('upstream timed out'), findsOneWidget);
    });

    testWidgets('the resources tab shows the machine, each thread, memory and temperatures', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 6000);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.speed_outlined));
      await tester.pumpAndSettle();
      // The server and its board.
      expect(find.text('Tower'), findsOneWidget);
      expect(find.text('ASUSTeK PRIME Z490-P'), findsOneWidget);
      // The CPU, its cores paired as Unraid shows them, each thread's use.
      expect(find.text('Intel Core i7-10700'), findsOneWidget);
      expect(find.text('4 núcleos · 8 threads'), findsOneWidget);
      expect(find.text('CPU 0 · 4'), findsOneWidget);
      expect(find.text('CPU 3 · 7'), findsOneWidget);
      expect(find.text('95%'), findsOneWidget);
      expect(find.text('4,10 GHz'), findsOneWidget);
      // Memory by who holds it; the system is what is left.
      expect(find.text('Cache ZFS'), findsOneWidget);
      expect(find.text('8,0 GiB'), findsOneWidget);
      expect(find.text('Sistema'), findsOneWidget);
      // 64 - 30 free - 10 cache - 8 ZFS - 6 Docker - 4 VMs.
      expect(find.text('6,0 GiB'), findsNWidgets(2));
      // The bar draws each part across its full height, as wide as its share.
      final bar = tester.getSize(find.byKey(const Key('memory-bar')));
      final parts = find.descendant(
        of: find.byKey(const Key('memory-bar')),
        matching: find.byType(ColoredBox),
      );
      final sizes = [
        for (final part in parts.evaluate().skip(1)) (part.renderObject! as RenderBox).size,
      ];
      expect(sizes, hasLength(6));
      expect(sizes.every((size) => size.height == bar.height), isTrue);
      // Free is the last part: 30 of 64 GiB.
      expect(sizes.last.width / bar.width, closeTo(30 / 64, 0.01));
      // Each card's figure in its heading sits at the heading's right edge.
      final figures = find.byKey(const Key('panel-trailing'));
      expect(figures, findsWidgets);
      for (final figure in figures.evaluate()) {
        final heading = find.ancestor(of: find.byWidget(figure.widget), matching: find.byType(Row));
        final right = tester.getTopRight(find.byWidget(figure.widget).first).dx;
        expect(right, greaterThan(tester.getTopRight(heading.first).dx - 1));
      }
      // The array, and the temperatures of the CPU, board and disks.
      expect(find.text('3 discos'), findsOneWidget);
      expect(find.text('2 de dados · 1 de paridade'), findsOneWidget);
      expect(find.text('Package id 0'), findsOneWidget);
      expect(find.text('61,5 °C'), findsOneWidget);
      expect(find.text('SYSTIN'), findsOneWidget);
      expect(find.text('em repouso'), findsWidgets);
    });

    testWidgets('the bell counts unread notifications and opens them', (tester) async {
      tester.view.physicalSize = const Size(1080, 3000);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.byTooltip('2 notificações não lidas'));
      await tester.pumpAndSettle();
      expect(find.text('Notificações'), findsOneWidget);
      expect(find.text('Não lidas (2)'), findsOneWidget);
      expect(find.text('Reallocated sector count is 9'), findsOneWidget);
      expect(find.text('Array health report [PASS]'), findsOneWidget);
      await tester.tap(find.text('Arquivadas'));
      await tester.pumpAndSettle();
      expect(find.text('Reallocated sector count is 9'), findsNothing);
      await tester.tap(find.text('Parity check finished (0 errors)'));
      await tester.pumpAndSettle();
      expect(find.text('Average speed: 180 MB/s'), findsOneWidget);
    });

    testWidgets('Docker off says so instead of an error', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      await open(
        tester,
        dashboard: () => Stream.value(sampleDashboard()),
        docker: () => Stream.value(DockerView(capabilities: sampleDashboard().capabilities)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Docker'));
      await tester.pumpAndSettle();
      expect(find.textContaining('O Docker não está disponível'), findsOneWidget);
    });
  });

  group('vms', () {
    Future<void> openVms(
      WidgetTester tester, {
      Role role = Role.viewer,
      Locale locale = const Locale('pt'),
    }) async {
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          secretStoreProvider.overrideWithValue(_MemoryStore()),
          ownerCheckProvider.overrideWithValue(_FakeOwner()),
          dashboardProvider.overrideWith((_, _) => Stream.value(sampleDashboard())),
          vmsProvider.overrideWith((_, _) => Stream.value(sampleVms())),
          notificationsProvider.overrideWith((_, _) => Stream.value(sampleNotifications())),
          vmIconProvider.overrideWith((_, _) async => _png),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(serversProvider.notifier)
          .add(_server('1', 'https://10.0.0.1:8750', role: role));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: UnraidApp(locale: locale),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VMs'));
      await tester.pumpAndSettle();
    }

    testWidgets('the VMs tab lists VMs with live CPU and filters them', (tester) async {
      await openVms(tester);
      expect(find.text('1 de 3 rodando'), findsOneWidget);
      // The VM with an icon chosen in Unraid shows it; the others a plain one.
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.computer_outlined), findsNWidgets(2));
      expect(find.text('Rodando · CPU 8,5 % · 2 vCPUs · 4,0 GiB'), findsOneWidget);
      await tester.tap(find.text('Desligadas'));
      await tester.pumpAndSettle();
      expect(find.text('ZorinOS'), findsOneWidget);
      expect(find.text('Home Server VM'), findsNothing);
    });

    testWidgets('the app speaks English on an English phone', (tester) async {
      await openVms(tester, role: Role.operator, locale: const Locale('en'));
      expect(find.text('1 of 3 running'), findsOneWidget);
      expect(find.text('Running · CPU 8.5 % · 2 vCPUs · 4.0 GiB'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      await tester.tap(find.text("debian's lab"));
      await tester.pumpAndSettle();
      expect(find.text('Force off'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
    });

    testWidgets('a viewer sees a VM but no actions', (tester) async {
      await openVms(tester);
      await tester.tap(find.text('Home Server VM'));
      await tester.pumpAndSettle();
      expect(find.text('Inicia sozinha'), findsOneWidget);
      expect(find.textContaining('só pode visualizar'), findsOneWidget);
      expect(find.text('Desligar'), findsNothing);
    });

    testWidgets('an operator gets the actions the state allows', (tester) async {
      await openVms(tester, role: Role.operator);
      await tester.tap(find.text('Home Server VM'));
      await tester.pumpAndSettle();
      for (final label in ['Desligar', 'Reiniciar', 'Pausar', 'Forçar desligamento']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('Iniciar'), findsNothing);
      expect(find.text('Retomar'), findsNothing);

      await tester.tap(find.text('Desligar'));
      await tester.pumpAndSettle();
      expect(find.text('Desligar Home Server VM?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    });

    testWidgets('forcing off waits for the person to tick that data may be lost', (tester) async {
      await openVms(tester, role: Role.operator);
      await tester.tap(find.text("debian's lab"));
      await tester.pumpAndSettle();
      expect(find.text('Retomar'), findsOneWidget);
      await tester.tap(find.text('Forçar desligamento'));
      await tester.pumpAndSettle();
      final force = find.widgetWithText(FilledButton, 'Forçar');
      expect(tester.widget<FilledButton>(force).onPressed, isNull);
      await tester.tap(find.text('Entendo que posso perder dados'));
      await tester.pump();
      expect(tester.widget<FilledButton>(force).onPressed, isNotNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  test('the VM view applies VMs and stats', () {
    final view = VmView(capabilities: sampleVms().capabilities)
        .apply({
          'type': 'vms',
          'data': [_vmJson('a', 'aaaa', 'running')],
        })
        .apply({
          'type': 'vmStats',
          'data': [
            {'uuid': 'aaaa', 'cpuPercent': 40, 'memoryBytes': 10},
          ],
        });
    expect(view.vm('aaaa')!.isRunning, isTrue);
    expect(view.stats['aaaa']!.cpuPercent, 40);
    expect(view.topics, ['vms', 'vmStats']);
    expect(VmView(capabilities: sampleDocker().capabilities).topics, isEmpty);
  });

  test('the Docker view applies containers and stats', () {
    final view = DockerView(capabilities: sampleDocker().capabilities)
        .apply({
          'type': 'containers',
          'data': [_containerJson('a', 'running')],
        })
        .apply({
          'type': 'containerStats',
          'data': [
            {'name': 'a', 'cpuPercent': 150.5, 'memoryBytes': 10},
          ],
        });
    expect(view.container('a')!.isRunning, isTrue);
    expect(view.stats['a']!.cpuPercent, 150.5);
    expect(view.topics, ['containers', 'containerStats']);
    expect(identical(view.apply({'type': 'system', 'data': {}}), view), isTrue);
  });

  test('the WebUI uses the address the phone reaches the server at', () {
    final container = DockerContainer.fromJson({
      ..._containerJson('a', 'running'),
      'webUi': 'http://[IP]:8080/web',
    });
    expect(
      container.webUiFor(Uri.parse('https://192.168.1.5:8750')).toString(),
      'http://192.168.1.5:8080/web',
    );
    final unsafe = DockerContainer.fromJson({
      ..._containerJson('b', 'running'),
      'webUi': 'javascript:alert(1)',
    });
    expect(unsafe.webUiFor(Uri.parse('https://192.168.1.5:8750')), isNull);
  });
}

Map<String, dynamic> _containerJson(String name, String state, {Map<String, dynamic>? extra}) => {
  'id': '0123456789ab',
  'name': name,
  'image': 'example/$name',
  'state': state,
  'status': state == 'running' ? 'Up 2 hours' : 'Exited (0) 2 days ago',
  'health': null,
  'createdAt': '2026-11-01T00:00:00.000Z',
  'network': 'bridge',
  'ports': <Object>[],
  'webUi': null,
  'iconUrl': null,
  'autostart': true,
  'managed': true,
  ...?extra,
};

DockerView sampleDocker() => DockerView(
  capabilities: Capabilities.fromJson({
    'agentVersion': '0.2.0',
    'features': [
      {'id': 'docker', 'available': true},
    ],
  }),
  containers: [
    DockerContainer.fromJson(_containerJson('backup-job', 'exited')),
    DockerContainer.fromJson(
      _containerJson(
        'nginx-proxy',
        'running',
        extra: {
          'status': 'Up 2 days (healthy)',
          'health': 'healthy',
          'webUi': 'http://[IP]:8080/',
          'ports': [
            {'privatePort': 80, 'publicPort': 8080, 'protocol': 'tcp'},
            {'privatePort': 9000, 'publicPort': null, 'protocol': 'tcp'},
          ],
        },
      ),
    ),
    DockerContainer.fromJson(_containerJson('plex', 'running')),
  ],
  stats: {
    'nginx-proxy': ContainerStats.fromJson({
      'name': 'nginx-proxy',
      'cpuPercent': 25,
      'memoryBytes': 1000000000,
      'memoryLimitBytes': 135000000000,
      'rxBytesPerSecond': 125000,
      'txBytesPerSecond': 62500,
      'readBytesPerSecond': 0,
      'writeBytesPerSecond': 4096,
    }),
  },
);

final _sampleLogs = ContainerLogs.fromJson({
  'name': 'nginx-proxy',
  'truncated': false,
  'lines': [
    {'stream': 'stdout', 'at': '2026-12-02T08:00:00.000Z', 'text': 'started'},
    {'stream': 'stderr', 'at': '2026-12-02T08:00:01.000Z', 'text': 'upstream timed out'},
  ],
});

/// Stands in for a network error, which reconnecting can fix.
class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}

Map<String, dynamic> _vmJson(String name, String uuid, String state) => {
  'uuid': uuid,
  'name': name,
  'state': state,
  'autostart': state == 'running',
  'vcpus': 2,
  'memoryBytes': 4 * 1024 * 1024 * 1024,
  if (name == 'Home Server VM') 'icon': 'debian.png',
};

VmView sampleVms() => VmView(
  capabilities: Capabilities.fromJson({
    'agentVersion': '0.2.0',
    'features': [
      {'id': 'vms', 'available': true},
    ],
  }),
  vms: [
    Vm.fromJson(_vmJson("debian's lab", '33333333-4444-4555-8666-777777777777', 'paused')),
    Vm.fromJson(_vmJson('Home Server VM', '11111111-2222-4333-8444-555555555555', 'running')),
    Vm.fromJson(_vmJson('ZorinOS', '44444444-5555-4666-8777-888888888888', 'shutoff')),
  ],
  stats: {
    '11111111-2222-4333-8444-555555555555': VmStats.fromJson({
      'uuid': '11111111-2222-4333-8444-555555555555',
      'cpuPercent': 8.5,
      'memoryBytes': 4 * 1024 * 1024 * 1024,
    }),
  },
);
