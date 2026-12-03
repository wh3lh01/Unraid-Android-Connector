import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';

void main() {
  // Failures such as a changed certificate are shown, never retried by themselves.
  runApp(ProviderScope(retry: (_, _) => null, child: const UnraidApp()));
}
