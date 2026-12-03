/// What a pairing QR code carries: where the agent is, the one-time code and the
/// certificate to pin.
class PairingInvite {
  const PairingInvite({required this.url, required this.code, required this.fingerprint});

  final Uri url;
  final String code;
  final String fingerprint;

  /// Null when [text] is not an invite this app can trust.
  static PairingInvite? tryParse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'unraid-agent' || uri.host != 'pair') return null;

    final url = Uri.tryParse(uri.queryParameters['url'] ?? '');
    final code = uri.queryParameters['code'] ?? '';
    final fingerprint = uri.queryParameters['fp'] ?? '';
    final isOrigin =
        url != null &&
        url.scheme == 'https' &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        (url.path.isEmpty || url.path == '/') &&
        !url.hasQuery &&
        !url.hasFragment;
    if (!isOrigin ||
        !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(code) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      return null;
    }
    return PairingInvite(
      url: url.replace(path: ''),
      code: code,
      fingerprint: fingerprint,
    );
  }
}
