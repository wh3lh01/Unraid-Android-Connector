import 'dart:io';

import 'package:crypto/crypto.dart';

/// The server did not present the certificate pinned when it was paired.
class PinMismatchException implements IOException {
  const PinMismatchException();
}

const _connectTimeout = Duration(seconds: 10);

/// An HTTP client that talks only to the holder of one certificate.
///
/// The pin is checked on the certificate the server proved it owns, after the
/// handshake and before anything is sent. `badCertificateCallback` alone is not
/// enough: it may be given another certificate of the chain.
HttpClient createPinnedHttpClient(String fingerprint) {
  return HttpClient()
    ..findProxy = null
    ..connectionTimeout = _connectTimeout
    ..connectionFactory = (uri, _, _) async {
      final task = await SecureSocket.startConnect(
        uri.host,
        uri.port,
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: (_) => true,
      );
      final socket = task.socket.then((socket) {
        final certificate = socket.peerCertificate;
        if (certificate == null || sha256.convert(certificate.der).toString() != fingerprint) {
          socket.destroy();
          throw const PinMismatchException();
        }
        return socket;
      });
      return ConnectionTask.fromSocket(socket, task.cancel);
    };
}
