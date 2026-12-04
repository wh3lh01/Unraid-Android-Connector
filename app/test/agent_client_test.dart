import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unraid_app/core/agent_client.dart';
import 'package:unraid_app/core/containers.dart';
import 'package:unraid_app/core/docker.dart';
import 'package:unraid_app/core/vms.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/monitoring.dart';
import 'package:unraid_app/core/servers.dart';
import 'package:unraid_app/core/pairing_invite.dart';
import 'package:unraid_app/core/pinned_http.dart';
import 'package:unraid_app/core/preferences.dart';
import 'package:unraid_app/core/server_profile.dart';

import 'agent_process.dart';

class _MemoryStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

Future<ServerProfile> pair(PairingInvite invite) =>
    AgentClient.pair(invite, deviceName: 'Test phone', serverName: 'Server');

Future<Capabilities> capabilities(ServerProfile server) async {
  final client = AgentClient(server);
  try {
    return await client.capabilities();
  } finally {
    client.close();
  }
}

void main() {
  late AgentProcess agent;
  setUp(() async => agent = await AgentProcess.start());
  tearDown(() => agent.stop());

  test('pairs, reads, and loses access when revoked', () async {
    final server = await pair(await agent.invite('viewer'));
    expect(server.role, Role.viewer);
    final read = await capabilities(server);
    expect(read.features.map((feature) => feature.id), [
      'system',
      'array',
      'disks',
      'docker',
      'vms',
      'hardware',
      'notifications',
    ]);

    await agent.revoke(server.id);
    await expectLater(
      capabilities(server),
      throwsA(isA<AgentException>().having((e) => e.isUnauthorized, 'unauthorized', true)),
    );
  });

  test('reads the hardware, notifications and VM icons from the real agent', () async {
    final server = await pair(await agent.invite('viewer'));
    final client = AgentClient(server);
    addTearDown(client.close);

    final hardware = await client.hardware();
    expect(hardware.name, 'Tower');
    expect(hardware.cpuCores, 4);
    expect(hardware.coreThreads.first, [0, 4]);
    expect(hardware.boardName, 'PRIME Z490-P');

    final system = await client.system();
    expect(system.threads, hasLength(8));
    expect(system.memory.zfsBytes, 8589934592);
    expect(system.memory.systemBytes(system.memoryTotalBytes), greaterThan(0));
    expect(system.cpuTemperature?.label, 'Package id 0');
    expect(system.cpuTemperature?.celsius, 52);

    final notifications = await client.notifications();
    expect(notifications.unread, hasLength(2));
    expect(notifications.worstUnread, Importance.warning);
    expect(notifications.archived.single.message, 'line one\nline two');

    final vms = await client.vms();
    final home = vms.firstWhere((vm) => vm.name == 'Home Server VM');
    expect(home.icon, 'debian.png');
    final icon = await client.vmIcon(home.icon!);
    expect(String.fromCharCodes(icon.sublist(1, 4)), 'PNG');
    await expectLater(
      client.vmIcon('missing.png'),
      throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 404)),
    );
  });

  test('reads system, array, disks and SMART from the real agent', () async {
    final server = await pair(await agent.invite('viewer'));
    final client = AgentClient(server);
    addTearDown(client.close);

    final system = await client.system();
    expect(system.cores, 8);
    expect(system.network.map((link) => link.name), ['br0']);
    final array = await client.array();
    expect(array.parityStatus, ParityStatus.paused);
    expect(array.progressPercent, 6.3);
    final disks = await client.disks();
    expect(disks.map((disk) => disk.slot), ['parity', 'disk1', 'cache', 'bulk', 'bulk2', 'flash']);
    expect(disks[1].filesystem!.type, 'xfs');

    final failing = await client.smart('disk1');
    expect(failing.isFailing, isTrue);
    expect(failing.attributes.first.failed, 'now');
    expect((await client.smart('bulk')).state, SmartState.standby);
    expect((await client.smart('flash')).state, SmartState.unsupported);
    await expectLater(
      client.smart('bulk2'),
      throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 503)),
    );
  });

  test('the live channel uses the pin and delivers subscribed topics', () async {
    final server = await pair(await agent.invite('viewer'));
    final client = AgentClient(server);
    addTearDown(client.close);
    final socket = await client.events();
    final types = <String>[];
    final done = Completer<void>();
    socket.listen((message) {
      types.add((jsonDecode(message as String) as Map<String, dynamic>)['type'] as String);
      if (types.contains('disks') && types.contains('system') && !done.isCompleted) {
        done.complete();
      }
    });
    socket.add(
      jsonEncode({
        'type': 'subscribe',
        'topics': ['system', 'disks'],
      }),
    );
    await done.future.timeout(const Duration(seconds: 10));
    expect(types.first, 'hello');
    expect(types, isNot(contains('array')));

    await agent.revoke(server.id);
    await socket.done.timeout(const Duration(seconds: 5));
  });

  test('the dashboard stops with the reason once the device is revoked', () async {
    final server = await pair(await agent.invite('viewer'));
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [serverProvider(server.id).overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    final seen = <AsyncValue<Dashboard>>[];
    container.listen(dashboardProvider(server.id), (_, next) => seen.add(next));

    Future<void> until(bool Function() check) async {
      for (var i = 0; i < 200 && !check(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(check(), isTrue);
    }

    // The topics arrive in any order.
    await until(() => seen.lastOrNull?.value?.disks != null && seen.last.value?.system != null);
    await agent.revoke(server.id);
    await until(() => seen.last.hasError);
    expect(
      seen.last.error,
      isA<AgentException>().having((e) => e.isUnauthorized, 'unauthorized', true),
    );
  });

  test('a new refresh rate reaches the open channel without reconnecting', () async {
    final server = await pair(await agent.invite('viewer'));
    final store = _MemoryStore()..values['preferences'] = jsonEncode({'refreshMs': 30000});
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        serverProvider(server.id).overrideWithValue(server),
        secretStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    await container.read(preferencesProvider.future);
    final readings = <SystemSnapshot>[];
    container.listen(dashboardProvider(server.id), (_, next) {
      final system = next.value?.system;
      if (system != null && !identical(system, readings.lastOrNull)) readings.add(system);
    });

    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    for (var i = 0; i < 100 && readings.isEmpty; i++) {
      await wait(50);
    }
    // At 30 s, the first reading is the only one for a while.
    await wait(2500);
    expect(readings, hasLength(1));

    await container.read(preferencesProvider.notifier).setRefresh(500);
    await wait(2600);
    // Every half second now: about five, and far more than the two of the default.
    expect(readings.length, greaterThanOrEqualTo(4));
    expect(container.read(dashboardProvider(server.id)).value!.connected, isTrue);
  });

  test('containers: viewers read, operators act and read logs', () async {
    final viewer = AgentClient(await pair(await agent.invite('viewer')));
    final operator = AgentClient(await pair(await agent.invite('operator')));
    addTearDown(viewer.close);
    addTearDown(operator.close);

    final containers = await viewer.containers();
    final nginx = containers.firstWhere((container) => container.name == 'nginx-proxy');
    expect(nginx.isRunning, isTrue);
    expect(nginx.webUi, 'http://[IP]:8080/');
    expect(containers.map((container) => container.name), contains('backup-job'));

    for (final denied in [
      viewer.containerAction('nginx-proxy', ContainerAction.stop),
      viewer.containerLogs('nginx-proxy'),
    ]) {
      await expectLater(
        denied,
        throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 403)),
      );
    }

    final stopped = await operator.containerAction('nginx-proxy', ContainerAction.stop);
    expect(stopped.changed, isTrue);
    expect(stopped.container!.state, ContainerState.exited);
    expect((await operator.containerAction('nginx-proxy', ContainerAction.stop)).changed, isFalse);
    expect(
      (await operator.containerAction('nginx-proxy', ContainerAction.start)).container!.isRunning,
      isTrue,
    );

    final logs = await operator.containerLogs('plex', tail: 2);
    expect(logs.lines.map((line) => line.isError), [true, false]);
    await expectLater(
      operator.containerAction('nope', ContainerAction.start),
      throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 404)),
    );
  });

  test('the Docker view gets containers, then stats with CPU', () async {
    final server = await pair(await agent.invite('viewer'));
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [serverProvider(server.id).overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    final seen = <DockerView>[];
    container.listen(dockerProvider(server.id), (_, next) {
      if (next.value case final view?) seen.add(view);
    });
    for (var i = 0; i < 100; i++) {
      if (seen.lastOrNull?.stats['nginx-proxy']?.cpuPercent != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(seen.last.containers, hasLength(6));
    expect(seen.last.stats['nginx-proxy']!.cpuPercent, 25);
  });

  test('VMs: viewers read, operators act by UUID, forcing off is confirmed', () async {
    final viewer = AgentClient(await pair(await agent.invite('viewer')));
    final operator = AgentClient(await pair(await agent.invite('operator')));
    addTearDown(viewer.close);
    addTearDown(operator.close);

    final vms = await viewer.vms();
    expect(vms.map((vm) => vm.name), contains("debian's lab"));
    final home = vms.firstWhere((vm) => vm.name == 'Home Server VM');
    expect(home.isRunning, isTrue);
    expect(home.allows(VmAction.start), isFalse);

    await expectLater(
      viewer.vmAction(home.uuid, VmAction.pause),
      throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 403)),
    );
    final paused = await operator.vmAction(home.uuid, VmAction.pause);
    expect(paused.changed, isTrue);
    expect(paused.vm!.state, VmState.paused);
    expect((await operator.vmAction(home.uuid, VmAction.resume)).vm!.isRunning, isTrue);

    final gaming = vms.firstWhere((vm) => vm.name == 'Windows 11 Gaming');
    await expectLater(
      operator.vmAction(gaming.uuid, VmAction.start),
      throwsA(isA<AgentException>().having((e) => e.statusCode, 'status', 409)),
    );

    final zorin = vms.firstWhere((vm) => vm.name == 'ZorinOS');
    expect((await operator.vmAction(zorin.uuid, VmAction.start)).vm!.isRunning, isTrue);
    // The app sends confirm=true; the agent refuses forcing off without it.
    final forced = await operator.vmAction(zorin.uuid, VmAction.forceStop);
    expect(forced.vm!.state, VmState.shutoff);
  });

  test('the VM view gets VMs, then stats with CPU', () async {
    final server = await pair(await agent.invite('viewer'));
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [serverProvider(server.id).overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    final seen = <VmView>[];
    container.listen(vmsProvider(server.id), (_, next) {
      if (next.value case final view?) seen.add(view);
    });
    String? uuid() => seen.lastOrNull?.vms?.firstWhere((vm) => vm.name == 'Home Server VM').uuid;
    for (var i = 0; i < 100; i++) {
      if (uuid() case final id? when seen.last.stats[id]?.cpuPercent != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(seen.last.vms, hasLength(4));
    expect(seen.last.stats[uuid()]!.cpuPercent, greaterThan(0));
  });

  test('a code works once', () async {
    final invite = await agent.invite('operator');
    expect((await pair(invite)).role, Role.operator);
    await expectLater(pair(invite), throwsA(isA<AgentException>()));
  });

  test('two servers alternate, each with its own pin and token', () async {
    final other = await AgentProcess.start();
    addTearDown(other.stop);
    final first = await pair(await agent.invite('viewer'));
    final second = await pair(await other.invite('viewer'));
    expect(first.fingerprint, isNot(second.fingerprint));
    for (final server in [first, second, first, second]) {
      expect((await capabilities(server)).features, hasLength(7));
    }
  });

  test('a changed certificate blocks pairing and reading', () async {
    final server = await pair(await agent.invite('viewer'));
    final impostor = await AgentProcess.start();
    addTearDown(impostor.stop);
    final moved = ServerProfile.fromJson({
      ...server.toJson(),
      'url': 'https://127.0.0.1:${impostor.port}',
    });
    await expectLater(capabilities(moved), throwsA(isA<PinMismatchException>()));

    final invite = await impostor.invite('viewer');
    final forged = PairingInvite(
      url: invite.url,
      code: invite.code,
      fingerprint: server.fingerprint,
    );
    await expectLater(pair(forged), throwsA(isA<PinMismatchException>()));
    // The code was never sent, so it is still good.
    await pair(invite);
  });

  test('showing the pinned certificate without its key is not enough', () async {
    final server = await pair(await agent.invite('viewer'));
    final impostor = await AgentProcess.start();
    addTearDown(impostor.stop);
    String pem(AgentProcess from, String name) =>
        File('${from.stateDir.path}/$name').readAsStringSync();

    final listener = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChainBytes(
          '${pem(impostor, 'tls-cert.pem')}\n${pem(agent, 'tls-cert.pem')}'.codeUnits,
        )
        ..usePrivateKeyBytes(pem(impostor, 'tls-key.pem').codeUnits),
    );
    final received = <int>[];
    listener.listen((socket) => socket.listen(received.addAll, onError: (_) {}));
    addTearDown(listener.close);

    final target = ServerProfile.fromJson({
      ...server.toJson(),
      'url': 'https://127.0.0.1:${listener.port}',
    });
    await expectLater(capabilities(target), throwsA(isA<PinMismatchException>()));
    expect(received, isEmpty);
  });
}
