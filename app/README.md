# Unraid Pilot & Dashboard

The Flutter app. See the [repository README](../README.md).

- Texts live in `lib/l10n/app_en.arb` (the template) and `lib/l10n/app_pt.arb`;
  `flutter pub get` generates `app_localizations*.dart` from them.
- `flutter test` starts the agent from `../agent/dist` on its fixtures, so run
  `npm ci && npm run build` in `../agent` first.
