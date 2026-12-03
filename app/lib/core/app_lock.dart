import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

/// Asks the phone's owner to prove it is them. Replaced in tests.
abstract interface class OwnerCheck {
  /// False when the phone has no screen lock at all.
  Future<bool> isAvailable();

  /// [reason] is shown by the system prompt, in the app's language.
  Future<bool> verify(String reason);
}

class DeviceOwnerCheck implements OwnerCheck {
  const DeviceOwnerCheck();

  @override
  Future<bool> isAvailable() => LocalAuthentication().isDeviceSupported();

  @override
  Future<bool> verify(String reason) async {
    try {
      return await LocalAuthentication().authenticate(localizedReason: reason);
    } on LocalAuthException {
      return false;
    }
  }
}

final ownerCheckProvider = Provider<OwnerCheck>((_) => const DeviceOwnerCheck());
final clockProvider = Provider<DateTime Function()>((_) => DateTime.now);

final appLockProvider = NotifierProvider<AppLock, bool>(AppLock.new);

/// True while locked. Starts locked, and locks again after [grace] in background.
class AppLock extends Notifier<bool> {
  static const grace = Duration(seconds: 60);

  DateTime? _leftAt;
  bool _isAsking = false;

  @override
  bool build() {
    final observer = AppLifecycleListener(onPause: _onPause, onResume: _onResume);
    ref.onDispose(observer.dispose);
    return true;
  }

  Future<void> unlock(String reason) async {
    if (!state || _isAsking) return;
    _isAsking = true;
    try {
      final check = ref.read(ownerCheckProvider);
      if (!await check.isAvailable() || await check.verify(reason)) {
        _leftAt = null;
        state = false;
      }
    } finally {
      _isAsking = false;
    }
  }

  void _onPause() => _leftAt = ref.read(clockProvider)();

  void _onResume() {
    final leftAt = _leftAt;
    _leftAt = null;
    if (leftAt == null) return;
    final away = ref.read(clockProvider)().difference(leftAt);
    // A negative time away means the clock was moved back.
    if (away >= grace || away.isNegative) state = true;
  }
}
