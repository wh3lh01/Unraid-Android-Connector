import 'package:flutter_test/flutter_test.dart';
import 'package:unraid_app/core/pairing_invite.dart';

void main() {
  final fingerprint = 'a' * 64;
  const code = 'AAAAAAAAAAAAAAAAAAAAAA';
  String invite({String url = 'https://10.0.0.10:8750', String? fp, String c = code}) =>
      'unraid-agent://pair?${Uri(queryParameters: {'url': url, 'code': c, 'fp': fp ?? fingerprint}).query}';

  test('reads a valid invite', () {
    final parsed = PairingInvite.tryParse(invite())!;
    expect(parsed.url, Uri.parse('https://10.0.0.10:8750'));
    expect(parsed.code, code);
    expect(parsed.fingerprint, fingerprint);
  });

  test('refuses anything else', () {
    for (final text in [
      '',
      'https://example.com',
      invite(url: 'http://10.0.0.10:8750'),
      invite(url: 'https://user@10.0.0.10:8750'),
      invite(url: 'https://10.0.0.10:8750/path'),
      invite(fp: 'abc'),
      invite(c: 'a b'),
    ]) {
      expect(PairingInvite.tryParse(text), isNull, reason: text);
    }
  });
}
