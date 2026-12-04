// Draws the project's pictures from the app itself: the screenshots in
// docs/screenshots, the Play Store icon and feature graphic in docs/play-store,
// and the launcher icons in android/. Every figure shown is made up.
//
// Not part of the test suite; run it from app/ after a change worth showing:
//
//   flutter test tool/store_assets_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:unraid_app/app.dart';
import 'package:unraid_app/core/agent_client.dart';
import 'package:unraid_app/core/app_lock.dart';
import 'package:unraid_app/core/containers.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/docker.dart';
import 'package:unraid_app/core/monitoring.dart';
import 'package:unraid_app/core/overview.dart';
import 'package:unraid_app/core/preferences.dart';
import 'package:unraid_app/core/server_info.dart';
import 'package:unraid_app/core/server_profile.dart';
import 'package:unraid_app/core/servers.dart';
import 'package:unraid_app/core/vms.dart';

const _gib = 1024 * 1024 * 1024;
const _tb = 1000 * 1000 * 1000 * 1000;
const _root = Key('root');

/// The icon's colours: a night sky, and the gauge's from sky blue to mint.
const _ink = Color(0xFF0B1220);
const _sky = Color(0xFF38BDF8);
const _mint = Color(0xFF34D399);
const _slate = Color(0xFF475569);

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

Capabilities _capabilities(List<String> features) => Capabilities.fromJson({
  'agentVersion': '0.11.0',
  'features': [
    for (final id in features) {'id': id, 'available': true},
  ],
});

Map<String, dynamic> _system({double cpu = 23, double rx = 4.2e6, double tx = 0.9e6}) => {
  'uptimeSeconds': 1123200,
  'cpu': {
    'cores': 16,
    'usagePercent': cpu,
    'threads': [
      for (var thread = 0; thread < 16; thread++) (cpu + 40 * math.sin(thread * 1.7)).clamp(2, 97),
    ],
    'mhz': 4650,
  },
  'memory': {
    'totalBytes': 64 * _gib,
    'availableBytes': 34 * _gib,
    'usedBytes': 30 * _gib,
    'freeBytes': 9 * _gib,
    'cacheBytes': 25 * _gib,
    'zfsBytes': 6 * _gib,
    'dockerBytes': 9 * _gib,
    'vmsBytes': 12 * _gib,
  },
  'temperatures': [
    {'chip': 'k10temp', 'kind': 'cpu', 'label': 'Tctl', 'celsius': 54.5},
    {'chip': 'k10temp', 'kind': 'cpu', 'label': 'Tccd1', 'celsius': 51},
    {'chip': 'nct6799', 'kind': 'board', 'label': 'SYSTIN', 'celsius': 33},
  ],
  'load': {'one': 3.12, 'five': 2.74, 'fifteen': 2.41},
  'network': [
    {'name': 'eth0', 'rxBytesPerSecond': rx, 'txBytesPerSecond': tx},
  ],
};

Dashboard _dashboard() => Dashboard(
  connected: true,
  capabilities: _capabilities(['system', 'array', 'disks', 'hardware', 'notifications']),
  system: SystemSnapshot.fromJson(_system()),
  array: ArrayStatus.fromJson({
    'version': '7.2.4',
    'mdState': 'STARTED',
    'parity': {
      'action': null,
      'status': 'idle',
      'positionBytes': null,
      'sizeBytes': null,
      'progressPercent': null,
      'speedBytesPerSecond': null,
      'remainingSeconds': null,
    },
    'lastParityCheck': {
      'startedAt': '2026-11-30T02:00:00.000Z',
      'finishedAt': '2026-11-30T17:40:00.000Z',
      'errors': 0,
      'exitCode': 0,
    },
  }),
  disks: [
    for (final (slot, type, device, size, used, temp, spunDown) in [
      ('parity', 'Parity', 'sdb', 16 * _tb, 0, 38, false),
      ('disk1', 'Data', 'sdc', 16 * _tb, 11.2 * _tb, 36, false),
      ('disk2', 'Data', 'sdd', 16 * _tb, 9.7 * _tb, null, true),
      ('disk3', 'Data', 'sde', 12 * _tb, 4.1 * _tb, 35, false),
      ('cache', 'Cache', 'nvme0n1', 2 * _tb, 0.74 * _tb, 41, false),
    ])
      Disk.fromJson({
        'slot': slot,
        'id': 'EXAMPLE_$slot',
        'device': device,
        'type': type,
        'status': 'DISK_OK',
        'transport': type == 'Cache' ? 'nvme' : 'ata',
        'rotational': type != 'Cache',
        'sizeBytes': size,
        'spunDown': spunDown,
        'temperatureCelsius': temp,
        'errors': 0,
        'filesystem': type == 'Parity'
            ? null
            : {
                'type': type == 'Cache' ? 'btrfs' : 'xfs',
                'status': 'Mounted',
                'sizeBytes': size,
                'usedBytes': used.round(),
                'freeBytes': (size - used).round(),
              },
      }),
  ],
);

Map<String, dynamic> _container(String name, String state, String image, {String? status}) => {
  'id': name.hashCode.toRadixString(16).padLeft(12, '0'),
  'name': name,
  'image': image,
  'state': state,
  'status': status ?? (state == 'running' ? 'Up 13 days' : 'Exited (0) 3 days ago'),
  'health': status?.contains('healthy') ?? false ? 'healthy' : null,
  'createdAt': '2026-11-01T00:00:00.000Z',
  'network': 'bridge',
  'ports': <Object>[],
  'webUi': state == 'running' ? 'http://[IP]:8080/' : null,
  'iconUrl': null,
  'autostart': state == 'running',
  'managed': true,
};

Map<String, dynamic> _stats(String name, double cpu, double memory, double rx, double tx) => {
  'name': name,
  'cpuPercent': cpu,
  'memoryBytes': (memory * _gib).round(),
  'memoryLimitBytes': 64 * _gib,
  'rxBytesPerSecond': rx,
  'txBytesPerSecond': tx,
  'readBytesPerSecond': rx / 3,
  'writeBytesPerSecond': tx / 2,
};

DockerView _docker() => DockerView(
  capabilities: _capabilities(['docker']),
  containers: [
    for (final (name, state, image, status) in [
      ('plex', 'running', 'plexinc/pms-docker', 'Up 13 days (healthy)'),
      ('nextcloud', 'running', 'nextcloud', null),
      ('home-assistant', 'running', 'homeassistant/home-assistant', 'Up 6 days (healthy)'),
      ('immich-server', 'running', 'immich-app/immich-server', null),
      ('nginx-proxy-manager', 'running', 'jc21/nginx-proxy-manager', null),
      ('vaultwarden', 'running', 'vaultwarden/server', 'Up 13 days (healthy)'),
      ('qbittorrent', 'exited', 'linuxserver/qbittorrent', null),
      ('minecraft', 'exited', 'itzg/minecraft-server', null),
    ])
      DockerContainer.fromJson(_container(name, state, image, status: status)),
  ],
  stats: {
    for (final (name, cpu, memory, rx, tx) in [
      ('plex', 38.4, 2.9, 310000.0, 5800000.0),
      ('immich-server', 12.1, 1.8, 42000.0, 9000.0),
      ('home-assistant', 4.2, 0.6, 18000.0, 12000.0),
      ('nextcloud', 2.7, 0.9, 54000.0, 26000.0),
      ('nginx-proxy-manager', 0.8, 0.2, 98000.0, 410000.0),
      ('vaultwarden', 0.1, 0.05, 900.0, 1200.0),
    ])
      name: ContainerStats.fromJson(_stats(name, cpu, memory, rx, tx)),
  },
);

const _windows = '11111111-2222-4333-8444-555555555555';
const _ubuntu = '22222222-3333-4444-8555-666666666666';
const _haos = '33333333-4444-4555-8666-777777777777';

VmView _vms() => VmView(
  capabilities: _capabilities(['vms']),
  vms: [
    for (final (uuid, name, state, vcpus, memory) in [
      (_windows, 'Windows 11 Gaming', 'running', 8, 16),
      (_ubuntu, 'Ubuntu Server', 'running', 4, 8),
      (_haos, 'Home Assistant OS', 'paused', 2, 4),
      ('44444444-5555-4666-8777-888888888888', 'Debian Lab', 'shutoff', 2, 4),
      ('55555555-6666-4777-8888-999999999999', 'pfSense', 'shutoff', 2, 2),
    ])
      Vm.fromJson({
        'uuid': uuid,
        'name': name,
        'state': state,
        'autostart': state == 'running',
        'vcpus': vcpus,
        'memoryBytes': memory * _gib,
      }),
  ],
  stats: {
    for (final (uuid, cpu, memory) in [(_windows, 46.0, 13.1), (_ubuntu, 7.5, 3.4)])
      uuid: VmStats.fromJson({
        'uuid': uuid,
        'cpuPercent': cpu,
        'memoryBytes': (memory * _gib).round(),
      }),
  },
);

Hardware _hardware() => Hardware.fromJson({
  'name': 'Tower',
  'unraidVersion': '7.2.4',
  'kernel': '6.12.24-Unraid',
  'cpu': {
    'model': 'AMD Ryzen 7 7700',
    'sockets': 1,
    'cores': 8,
    'threads': 16,
    'maxMhz': 5390,
    'minMhz': 545,
    'cacheKiB': {'l1d': 32, 'l1i': 32, 'l2': 1024, 'l3': 32768},
    'virtualization': 'AMD-V',
    'iommu': true,
    'coreThreads': [
      for (var core = 0; core < 8; core++) [core, core + 8],
    ],
  },
  'system': {'vendor': null, 'name': null},
  'board': {
    'vendor': 'ASRock',
    'name': 'B650M Pro RS',
    'biosVersion': '3.10',
    'biosDate': '09/12/2025',
  },
  'memory': {'totalBytes': 64 * _gib},
});

NotificationsView _notifications() => NotificationsView(
  capabilities: _capabilities(['notifications']),
  notifications: ServerNotifications.fromJson({
    'unread': [
      {
        'id': 'a.notify',
        'timestamp': '2026-12-04T09:00:00.000Z',
        'event': 'Unraid Status',
        'subject': 'Array health report [PASS]',
        'description': 'Array has 5 disks',
        'message': null,
        'importance': 'normal',
        'link': null,
      },
    ],
    'archived': const <Object>[],
  }),
);

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/dev/flutter';
  final dir = '$root/bin/cache/artifacts/material_fonts';
  for (final (family, files) in [
    ('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']),
    ('MaterialIcons', ['materialicons-regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final file in files) {
      final bytes = File('$dir/$file').readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }
}

/// Writes what is under the root, at the view's own pixel ratio unless told.
Future<Uint8List> _shot(WidgetTester tester, String path, {double? ratio}) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  late Uint8List png;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_root));
    final image = await boundary.toImage(pixelRatio: ratio ?? tester.view.devicePixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    png = bytes!.buffer.asUint8List();
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(png);
  });
  return png;
}

/// The gauge over a server: what the app is for at a glance.
class _IconPainter extends CustomPainter {
  const _IconPainter({required this.scale, this.square = false, this.rounded = false});

  /// Of the canvas, for the drawing's unit square.
  final double scale;

  /// Fills the canvas: the Play Store rounds the corners itself.
  final bool square;

  /// A tile with rounded corners, for launchers without adaptive icons.
  final bool rounded;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (square) canvas.drawRect(Offset.zero & size, Paint()..color = _ink);
    if (rounded) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(side * 0.22)),
        Paint()..color = _ink,
      );
    }
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(side * scale)
      ..translate(-0.5, -0.5);
    const center = Offset(0.5, 0.45);
    const radius = 0.33;
    final arc = Rect.fromCircle(center: center, radius: radius);
    const start = 0.75 * math.pi;
    const sweep = 1.5 * math.pi;
    const value = 0.72;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.085
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arc, start, sweep, false, stroke..color = const Color(0xFF1E2B44));
    canvas.drawArc(
      arc,
      start,
      sweep * value,
      false,
      stroke
        ..color = _sky
        ..shader = const SweepGradient(
          center: Alignment(0, -0.1),
          startAngle: start,
          endAngle: start + sweep * value,
          colors: [_sky, _mint],
        ).createShader(arc),
    );
    const angle = start + sweep * value;
    final tip = center + Offset(math.cos(angle), math.sin(angle)) * 0.22;
    canvas
      ..drawLine(
        center,
        tip,
        Paint()
          ..color = const Color(0xFFF1F5F9)
          ..strokeWidth = 0.05
          ..strokeCap = StrokeCap.round,
      )
      ..drawCircle(center, 0.06, Paint()..color = const Color(0xFFF1F5F9));
    for (var bay = 0; bay < 2; bay++) {
      final top = 0.67 + bay * 0.115;
      canvas
        ..drawRRect(
          RRect.fromLTRBR(0.34, top, 0.66, top + 0.085, const Radius.circular(0.022)),
          Paint()..color = _slate,
        )
        ..drawCircle(Offset(0.605, top + 0.0425), 0.017, Paint()..color = _mint)
        ..drawRRect(
          RRect.fromLTRBR(0.38, top + 0.034, 0.52, top + 0.051, const Radius.circular(0.008)),
          Paint()..color = const Color(0xFF94A3B8),
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) => false;
}

Widget _framed(Widget child, Size size) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      key: _root,
      child: SizedBox.fromSize(size: size, child: child),
    ),
  ),
);

Future<void> _icon(WidgetTester tester, String path, int pixels, _IconPainter painter) async {
  await tester.pumpWidget(_framed(CustomPaint(painter: painter), const Size.square(100)));
  await _shot(tester, path, ratio: pixels / 100);
}

void main() {
  testWidgets('store assets', (tester) async {
    await tester.runAsync(_loadFonts);
    // Made-up figures that do not read fail here, not as a server out of reach.
    (_dashboard(), _docker(), _vms(), _hardware(), _notifications());
    WidgetsApp.debugAllowBannerOverride = false;
    addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
    const docs = '../docs';
    addTearDown(tester.view.reset);

    // Moves on two seconds a reading, as the agent's do.
    var clock = DateTime(2026, 12, 4, 21, 30);
    final store = _MemoryStore()
      ..values['preferences'] = jsonEncode(const Preferences(mode: AppMode.dark).toJson());
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        secretStoreProvider.overrideWithValue(store),
        ownerCheckProvider.overrideWithValue(_Owner()),
        clockProvider.overrideWithValue(() => clock),
        dashboardProvider.overrideWith((_, _) => Stream.value(_dashboard())),
        dockerProvider.overrideWith((_, _) => Stream.value(_docker())),
        vmsProvider.overrideWith((_, _) => Stream.value(_vms())),
        overviewProvider.overrideWith(
          (_, _) => Stream.value(Overview(dashboard: _dashboard(), docker: _docker(), vms: _vms())),
        ),
        hardwareProvider.overrideWith((_, _) async => _hardware()),
        notificationsProvider.overrideWith((_, _) => Stream.value(_notifications())),
        vmIconProvider.overrideWith((_, _) async => throw StateError('No icon')),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(serversProvider.notifier)
        .add(
          ServerProfile(
            id: '1',
            name: 'Tower',
            url: Uri.parse('https://192.168.1.10:8750'),
            fingerprint: 'a' * 64,
            role: Role.operator,
            token: 'token',
          ),
        );
    // Three minutes of readings, so the charts have a past.
    final history = container.read(systemHistoryProvider('1').notifier);
    for (var reading = 0; reading < 90; reading++) {
      clock = clock.add(const Duration(seconds: 2));
      final wave = math.sin(reading / 7) + 0.5 * math.sin(reading / 2.3);
      history.record(
        SystemSnapshot.fromJson(
          _system(cpu: 24 + 14 * wave, rx: (4.2 + 2.5 * wave) * 1e6, tx: (0.9 + 0.5 * wave) * 1e6),
        ),
      );
    }

    // A phone held upright: 1080 × 1920.
    tester.view.devicePixelRatio = 2.625;
    tester.view.physicalSize = const Size(1080, 1920);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _root,
        child: UncontrolledProviderScope(
          container: container,
          child: const UnraidApp(locale: Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tower'));
    await tester.pumpAndSettle();
    for (final (index, (icon, name)) in [
      (Icons.dashboard_outlined, 'dashboard'),
      (Icons.speed_outlined, 'resources'),
      (Icons.widgets_outlined, 'docker'),
      (Icons.computer_outlined, 'vms'),
    ].indexed) {
      if (index > 0) {
        await tester.tap(find.byIcon(icon).last);
        await tester.pumpAndSettle();
      }
      await _shot(tester, '$docs/screenshots/phone-${index + 1}-$name.png');
    }
    await tester.tap(find.byIcon(Icons.dashboard_outlined).last);
    await tester.pumpAndSettle();

    // Turned sideways the full screens open: 1920 × 1080.
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();
    final landscape = <Uint8List>[];
    for (final (index, name) in ['dashboard', 'resources', 'docker', 'vms'].indexed) {
      if (index > 0) {
        await tester.fling(find.byType(PageView), const Offset(-500, 0), 1500);
        await tester.pumpAndSettle();
      }
      landscape.add(await _shot(tester, '$docs/screenshots/landscape-${index + 1}-$name.png'));
    }

    // A tablet: 2560 × 1600.
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(2560, 1600);
    await tester.pumpAndSettle();
    await _shot(tester, '$docs/screenshots/tablet-2-vms.png');
    await tester.fling(find.byType(PageView), const Offset(600, 0), 1500);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(600, 0), 1500);
    await tester.pumpAndSettle();
    await _shot(tester, '$docs/screenshots/tablet-1-resources.png');

    // The icons, drawn on their own.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 1024);
    await _icon(
      tester,
      '$docs/play-store/icon-512.png',
      512,
      const _IconPainter(scale: 0.92, square: true),
    );
    await _icon(
      tester,
      '$docs/images/icon.png',
      256,
      const _IconPainter(scale: 0.92, rounded: true),
    );
    const res = 'android/app/src/main/res';
    for (final (density, factor) in [
      ('mdpi', 1.0),
      ('hdpi', 1.5),
      ('xhdpi', 2.0),
      ('xxhdpi', 3.0),
      ('xxxhdpi', 4.0),
    ]) {
      await _icon(
        tester,
        '$res/mipmap-$density/ic_launcher.png',
        (48 * factor).round(),
        const _IconPainter(scale: 0.92, rounded: true),
      );
      // Adaptive icons keep the drawing inside the middle 66 of 108 dp.
      await _icon(
        tester,
        '$res/mipmap-$density/ic_launcher_foreground.png',
        (108 * factor).round(),
        const _IconPainter(scale: 0.74),
      );
    }

    // The Play Store's feature graphic: 1024 × 500.
    tester.view.physicalSize = const Size(1024, 500);
    await tester.pumpWidget(
      _framed(_FeatureGraphic(screenshot: landscape.first), const Size(1024, 500)),
    );
    await _shot(tester, '$docs/play-store/feature-graphic.png', ratio: 1);
  });
}

class _FeatureGraphic extends StatelessWidget {
  const _FeatureGraphic({required this.screenshot});

  final Uint8List screenshot;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: _ink,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(56, 40, 40, 40),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox.square(
                  dimension: 84,
                  child: CustomPaint(painter: _IconPainter(scale: 0.92, rounded: true)),
                ),
                const SizedBox(height: 22),
                const Text(
                  'Unraid Pilot\n& Dashboard',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 40,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF8FAFC),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Your Unraid server, live on your phone.',
                  style: TextStyle(fontFamily: 'Roboto', fontSize: 19, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final label in ['System', 'Array & SMART', 'Docker', 'VMs'])
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: _sky.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontFamily: 'Roboto',
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _sky,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 24),
          DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(screenshot, width: 520, filterQuality: FilterQuality.high),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
