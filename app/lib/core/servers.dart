import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'demo.dart';
import 'server_profile.dart';

/// The only place secrets are kept. Replaced by a map in tests.
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class DeviceSecretStore implements SecretStore {
  const DeviceSecretStore();

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
}

final secretStoreProvider = Provider<SecretStore>((_) => const DeviceSecretStore());

final serversProvider = AsyncNotifierProvider<Servers, List<ServerProfile>>(Servers.new);

class Servers extends AsyncNotifier<List<ServerProfile>> {
  static const _key = 'servers';

  @override
  Future<List<ServerProfile>> build() async {
    final text = await ref.watch(secretStoreProvider).read(_key);
    if (text == null) return const [];
    return [
      for (final json in jsonDecode(text) as List)
        ServerProfile.fromJson(json as Map<String, dynamic>),
    ];
  }

  /// Pairing again with the same address replaces the previous pairing.
  Future<void> add(ServerProfile server) async {
    final others = (await future).where((other) => other.url != server.url);
    await _save([...others, server]);
  }

  Future<void> remove(String id) async =>
      _save([...(await future).where((server) => server.id != id)]);

  Future<void> _save(List<ServerProfile> servers) async {
    final text = jsonEncode([for (final server in servers) server.toJson()]);
    await ref.read(secretStoreProvider).write(_key, text);
    state = AsyncData(servers);
  }
}

/// Null once the server is removed. The demo server is always there.
final serverProvider = Provider.autoDispose.family<ServerProfile?, String>((ref, id) {
  if (isDemo(id)) return demoServer;
  final servers = ref.watch(serversProvider).value ?? const <ServerProfile>[];
  return servers.where((server) => server.id == id).firstOrNull;
});
