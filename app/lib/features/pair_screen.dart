import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/agent_client.dart';
import '../core/pairing_invite.dart';
import '../core/pinned_http.dart';
import '../core/servers.dart';
import '../l10n/l10n.dart';
import 'error_text.dart';

class PairScreen extends ConsumerStatefulWidget {
  const PairScreen({super.key});

  @override
  ConsumerState<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends ConsumerState<PairScreen> {
  final _link = TextEditingController();
  final _serverName = TextEditingController();
  final _deviceName = TextEditingController();
  var _named = false;

  PairingInvite? _invite;
  String? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_named) {
      _deviceName.text = context.l10n.defaultDeviceName;
      _named = true;
    }
  }

  @override
  void dispose() {
    _link.dispose();
    _serverName.dispose();
    _deviceName.dispose();
    super.dispose();
  }

  void _read(String text) {
    if (_invite != null) return;
    final invite = PairingInvite.tryParse(text);
    setState(() {
      _invite = invite;
      _error = invite == null ? context.l10n.notPairingCode : null;
      if (invite != null) _serverName.text = invite.url.host;
    });
  }

  Future<void> _pair(PairingInvite invite) async {
    final serverName = _serverName.text.trim();
    final deviceName = _deviceName.text.trim();
    if (serverName.isEmpty || deviceName.isEmpty) {
      setState(() => _error = context.l10n.fillBothNames);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final server = await AgentClient.pair(invite, deviceName: deviceName, serverName: serverName);
      await ref.read(serversProvider.notifier).add(server);
      if (mounted) context.go('/');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (error) {
          PinMismatchException() => context.l10n.pairPinMismatch,
          AgentException(isUnauthorized: true) => context.l10n.pairCodeExpired,
          _ => describeError(context.l10n, error),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final invite = _invite;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.pairTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (invite == null) ..._scan() else ..._confirm(invite),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
    );
  }

  List<Widget> _scan() => [
    SizedBox(
      height: 320,
      child: MobileScanner(
        onDetect: (capture) {
          final text = capture.barcodes.firstOrNull?.rawValue;
          if (text != null) _read(text);
        },
        errorBuilder: (_, _) => Center(child: Text(context.l10n.cameraUnavailable)),
      ),
    ),
    const SizedBox(height: 16),
    TextField(
      controller: _link,
      decoration: InputDecoration(labelText: context.l10n.pasteLink),
      onSubmitted: _read,
    ),
  ];

  List<Widget> _confirm(PairingInvite invite) => [
    Text(context.l10n.pairServer(invite.url.authority)),
    const SizedBox(height: 8),
    Text(context.l10n.pairCertificate(invite.fingerprint.substring(0, 16))),
    const SizedBox(height: 16),
    TextField(
      controller: _serverName,
      maxLength: 64,
      decoration: InputDecoration(labelText: context.l10n.serverName),
    ),
    TextField(
      controller: _deviceName,
      maxLength: 64,
      decoration: InputDecoration(labelText: context.l10n.deviceName),
    ),
    const SizedBox(height: 16),
    FilledButton(
      onPressed: _busy ? null : () => _pair(invite),
      child: Text(_busy ? context.l10n.pairing : context.l10n.pairAction),
    ),
    TextButton(
      onPressed: _busy ? null : () => setState(() => _invite = null),
      child: Text(context.l10n.scanAnother),
    ),
  ];
}
