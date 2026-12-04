// Draws the project's pictures from the app itself: the screenshots in
// docs/screenshots, the Play Store icon and feature graphic in docs/play-store,
// and the launcher icons in android/. Every figure shown is made up, and the
// same as the app's demo shows: they live in lib/core/demo.dart.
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
import 'package:unraid_app/core/app_lock.dart';
import 'package:unraid_app/core/containers.dart';
import 'package:unraid_app/core/dashboard.dart';
import 'package:unraid_app/core/demo.dart';
import 'package:unraid_app/core/overview.dart';
import 'package:unraid_app/core/preferences.dart';
import 'package:unraid_app/core/server_info.dart';
import 'package:unraid_app/core/server_profile.dart';
import 'package:unraid_app/core/servers.dart';
import 'package:unraid_app/core/vms.dart';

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
    (demoDashboard(), demoDocker(), demoVms(), demoHardware(), demoNotifications());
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
        dashboardProvider.overrideWith((_, _) => Stream.value(demoDashboard())),
        dockerProvider.overrideWith((_, _) => Stream.value(demoDocker())),
        vmsProvider.overrideWith((_, _) => Stream.value(demoVms())),
        overviewProvider.overrideWith(
          (_, _) => Stream.value(
            Overview(dashboard: demoDashboard(), docker: demoDocker(), vms: demoVms()),
          ),
        ),
        hardwareProvider.overrideWith((_, _) async => demoHardware()),
        notificationsProvider.overrideWith((_, _) => Stream.value(demoNotifications())),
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
      history.record(demoReading(reading));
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
