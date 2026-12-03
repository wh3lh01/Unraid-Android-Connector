import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps the screen on while the full-screen dashboard is shown. It is the
/// window's own flag, so the phone sleeps as usual once the app is left or the
/// dashboard closes, and no permission is needed.
abstract final class ScreenAwake {
  static const channel = OptionalMethodChannel('unraid_app/screen');

  static Future<void> keepOn(bool on) async {
    try {
      await channel.invokeMethod<void>('keepOn', on);
    } on PlatformException {
      // The screen then sleeps as usual; nothing else depends on it.
    }
  }
}

/// The wallpaper's accent colour (Material You), on Android 12 and later.
abstract final class SystemColors {
  static Future<Color?> accent() async {
    try {
      final value = await ScreenAwake.channel.invokeMethod<int>('accentColor');
      return value == null ? null : Color(value);
    } on PlatformException {
      return null;
    }
  }
}

/// Null where the phone has no wallpaper colours; the app then uses its own.
final systemAccentProvider = FutureProvider<Color?>((_) => SystemColors.accent());
