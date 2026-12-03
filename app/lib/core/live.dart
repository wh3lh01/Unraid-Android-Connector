import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'pinned_http.dart';
import 'preferences.dart';
import 'servers.dart';

/// What a screen keeps from the live channel.
abstract interface class LiveState<T extends LiveState<T>> {
  Capabilities get capabilities;

  /// The topics to subscribe to, given what the server can serve.
  List<String> get topics;

  /// Applies one `{"type": …, "data": …}` message; returns itself if unchanged.
  T apply(Object? message);

  /// The same figures, flagged as the last seen while the app reconnects.
  T disconnected();
}

/// Errors that reconnecting cannot fix: the app stops and says why.
bool isFinal(Object error) =>
    error is PinMismatchException || (error is AgentException && error.statusCode < 500);

const _maxBackoff = Duration(seconds: 30);

/// Live updates for one server. Each connection first asks over HTTP, which
/// reports revocation or a changed certificate plainly, then subscribes. The
/// socket closes when the provider is disposed, so the agent stops reading.
Stream<T> liveUpdates<T extends LiveState<T>>(
  Ref ref,
  String id,
  T Function(Capabilities capabilities, T? previous) connected,
) async* {
  final server = ref.watch(serverProvider(id));
  if (server == null) throw StateError('Server removed');

  var disposed = false;
  WebSocket? socket;
  AgentClient? client;
  ref.onDispose(() {
    disposed = true;
    unawaited(socket?.close());
    client?.close();
  });

  T? current;
  var failures = 0;
  int pace() => ref.read(preferencesProvider).value?.refreshMs ?? defaultRefreshMs;
  void subscribe() {
    final topics = current?.topics;
    if (topics == null) return;
    // An agent older than the pace ignores it and keeps its own two seconds.
    try {
      socket?.add(jsonEncode({'type': 'subscribe', 'topics': topics, 'intervalMs': pace()}));
    } on StateError {
      // Closing; the next connection subscribes with the new pace.
    }
  }

  // A new pace goes to the open channel; there is no need to reconnect.
  ref.listen(preferencesProvider.select((prefs) => prefs.value?.refreshMs), (before, after) {
    if (before != after) subscribe();
  });
  while (!disposed) {
    client = AgentClient(server);
    try {
      current = connected(await client.capabilities(), current);
      yield current;
      socket = await client.events();
      subscribe();
      await for (final message in socket) {
        failures = 0;
        final next = current!.apply(message is String ? jsonDecode(message) : null);
        if (identical(next, current)) continue;
        current = next;
        yield next;
      }
    } catch (error) {
      if (disposed) return;
      if (isFinal(error) || current == null) rethrow;
    } finally {
      unawaited(socket?.close());
      socket = null;
      client.close();
    }
    if (disposed) return;
    // The channel dropped: keep the last figures, flagged, and try again.
    current = current!.disconnected();
    yield current;
    final seconds = min(_maxBackoff.inSeconds, 1 << min(failures++, 5));
    await Future<void>.delayed(Duration(seconds: seconds));
  }
}
