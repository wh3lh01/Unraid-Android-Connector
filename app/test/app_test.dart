import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show AlertDialog, FilledButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:unraid_app/app.dart';
import 'package:unraid_app/core/agent_client.dart';
import 'package:unraid_app/core/app_lock.dart';
import 'package:unraid_app/core/containers.dart';
import 'package:unraid_app/core/docker.dart';
import 'package:unraid_app/core/vms.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/monitoring.dart';
import 'package:unraid_app/core/pinned_http.dart';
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
    ],
  }),
  system: SystemSnapshot.fromJson({
    'uptimeSeconds': 90061,
    'cpu': {'cores': 8, 'usagePercent': 12.5},
    'memory': {'totalBytes': 64 * _gib, 'availableBytes': 48 * _gib, 'usedBytes': 16 * _gib},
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
    }) async {
      owner = _FakeOwner()..accepts = accepts;
      now = DateTime(2026);
      final store = _MemoryStore();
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
      expect(find.text('Sistema'), findsNothing);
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
      tester.view.physicalSize = const Size(1080, 4000);
      addTearDown(tester.view.reset);
      await open(tester, dashboard: () => Stream.value(sampleDashboard()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server 1'));
      await tester.pumpAndSettle();

      expect(find.text('13 %'), findsOneWidget);
      expect(find.text('16,0 GiB de 64,0 GiB'), findsOneWidget);
      expect(find.textContaining('Ligado há 1 d 1 h'), findsOneWidget);
      expect(find.text('↓ 10,0 Mbps   ↑ 1,0 Mbps'), findsOneWidget);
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
      expect(find.text('Sistema'), findsNothing);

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
