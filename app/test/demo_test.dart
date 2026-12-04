import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:unraid_app/app.dart';
import 'package:unraid_app/core/agent_client.dart';
import 'package:unraid_app/core/app_lock.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/demo.dart';
import 'package:unraid_app/core/server_profile.dart';
import 'package:unraid_app/core/servers.dart';

class _MemoryStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _Owner implements OwnerCheck {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> verify(String reason) async => true;
}

/// Every connection the app could open starts with an [HttpClient], the live
/// channel's included: counting them counts every request an AgentClient makes.
class _NoNetwork extends HttpOverrides {
  var clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    throw StateError('The demo opened a connection');
  }
}

void main() {
  late _NoNetwork network;
  late _MemoryStore store;
  late ProviderContainer container;

  /// A fresh install: nothing paired, and no provider replaced.
  Future<void> open(WidgetTester tester, {bool paired = false}) async {
    network = _NoNetwork();
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = null);
    store = _MemoryStore();
    if (paired) {
      store.values['servers'] = jsonEncode([
        {
          'id': '1',
          'name': 'Server 1',
          'url': 'https://10.0.0.1:8750',
          'fingerprint': 'a' * 64,
          'role': 'viewer',
          'token': 'token',
        },
      ]);
    }
    var now = DateTime(2026, 12, 4, 21, 30);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        secretStoreProvider.overrideWithValue(store),
        ownerCheckProvider.overrideWithValue(_Owner()),
        clockProvider.overrideWithValue(() => now = now.add(const Duration(seconds: 2))),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const UnraidApp(locale: Locale('en')),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Unmounts the app and stops the demo's readings before the test ends.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump();
    expect(network.clients, 0);
  }

  Future<void> tab(WidgetTester tester, IconData icon) async {
    await tester.tap(find.byIcon(icon).last);
    await tester.pumpAndSettle();
  }

  testWidgets('the guard sees an AgentClient connect', (tester) async {
    network = _NoNetwork();
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = null);
    final server = ServerProfile(
      id: '1',
      name: 'Server 1',
      url: Uri.parse('https://10.0.0.1:8750'),
      fingerprint: 'a' * 64,
      role: Role.viewer,
      token: 'token',
    );
    expect(() => AgentClient(server), throwsStateError);
    expect(network.clients, 1);
  });

  testWidgets('a fresh install opens the demo and every tab fills without a network', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 6000);
    addTearDown(tester.view.reset);
    await open(tester);
    expect(find.text('No servers paired'), findsOneWidget);

    await tester.tap(find.text('Try the demo'));
    await tester.pumpAndSettle();
    expect(find.text('Tower'), findsOneWidget);
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('disk1'), findsOneWidget);
    // Three minutes of history are there from the start.
    expect(container.read(systemHistoryProvider(demoServerId)).cpu.length, SystemHistory.length);

    // The figures move on with each reading.
    final before = container.read(dashboardProvider(demoServerId)).value!.system!.cpuPercent;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final after = container.read(dashboardProvider(demoServerId)).value!.system!.cpuPercent;
    expect(after, isNot(before));

    await tab(tester, Icons.speed_outlined);
    expect(find.text('AMD Ryzen 7 7700'), findsOneWidget);

    await tab(tester, Icons.widgets_outlined);
    expect(find.text('plex'), findsOneWidget);
    expect(find.text('minecraft'), findsOneWidget);

    await tab(tester, Icons.computer_outlined);
    expect(find.text('Windows 11 Gaming'), findsOneWidget);
    expect(find.text('pfSense'), findsOneWidget);

    await tab(tester, Icons.dashboard_outlined);
    await tester.tap(find.byTooltip('1 unread notification'));
    await tester.pumpAndSettle();
    expect(find.text('Array health report [PASS]'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('disk1'));
    await tester.pumpAndSettle();
    expect(find.text('EXAMPLE_disk1'), findsOneWidget);
    await tester.tap(find.text('Read SMART'));
    await tester.pumpAndSettle();
    expect(find.text('Reallocated Sector Ct'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Leaving returns to the list, and nothing of the demo was saved.
    await tester.tap(find.byTooltip('Show menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave the demo'));
    await tester.pumpAndSettle();
    expect(find.text('No servers paired'), findsOneWidget);
    expect(store.values.containsKey('servers'), isFalse);
    expect(await container.read(serversProvider.future), isEmpty);

    await close(tester);
  });

  testWidgets('demo actions change only the demo, logs included', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    addTearDown(tester.view.reset);
    await open(tester);
    await tester.tap(find.text('Try the demo'));
    await tester.pumpAndSettle();

    await tab(tester, Icons.widgets_outlined);
    await tester.tap(find.text('qbittorrent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('qbittorrent: Started'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Starting qbittorrent'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tab(tester, Icons.computer_outlined);
    await tester.tap(find.text('Debian Lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    // Its message waits for the container's to go.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Debian Lab: started'), findsOneWidget);
    expect(find.text('Pause'), findsOneWidget);

    await close(tester);
  });

  testWidgets('the demo is also in the menu, and lying down shows its full screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    addTearDown(tester.view.reset);
    await open(tester, paired: true);
    expect(find.text('Server 1'), findsOneWidget);
    // A paired server hides the empty list's button; the menu still has it.
    await tester.tap(find.byTooltip('Show menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try the demo'));
    await tester.pumpAndSettle();
    expect(find.text('Tower'), findsOneWidget);

    tester.view.physicalSize = const Size(2340, 1080);
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    for (final title in ['Resources · ', 'Docker · ', 'VMs · ']) {
      await tester.fling(find.byType(PageView), const Offset(-600, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.textContaining(title), findsOneWidget);
    }
    expect(find.text('Windows 11 Gaming'), findsOneWidget);
    expect((await container.read(serversProvider.future)).map((server) => server.id), ['1']);

    await close(tester);
  });
}
