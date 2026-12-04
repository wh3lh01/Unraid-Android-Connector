<p align="center">
  <img src="docs/play-store/feature-graphic.png" alt="Unraid Pilot & Dashboard" width="760">
</p>

# Unraid Pilot & Dashboard

Watch and run an Unraid 7 server from an Android phone: CPU, memory, array,
disks and SMART, Docker containers and VMs, live. A small agent runs on the
server as a plugin; the phone pairs with it by QR code and talks to it only over
TLS pinned to that server's own certificate. Nothing goes through a cloud
service.

<p align="center">
  <img src="docs/screenshots/phone-1-dashboard.png" alt="Dashboard" width="200">
  <img src="docs/screenshots/phone-2-resources.png" alt="Resources" width="200">
  <img src="docs/screenshots/phone-3-docker.png" alt="Docker" width="200">
  <img src="docs/screenshots/phone-4-vms.png" alt="VMs" width="200">
</p>

Turn the phone sideways and each tab becomes a full-screen board; swipe to go
from one to the next.

<p align="center">
  <img src="docs/screenshots/landscape-1-dashboard.png" alt="Full-screen dashboard" width="400">
  <img src="docs/screenshots/landscape-2-resources.png" alt="Full-screen resources" width="400">
  <img src="docs/screenshots/landscape-3-docker.png" alt="Full-screen Docker" width="400">
  <img src="docs/screenshots/landscape-4-vms.png" alt="Full-screen VMs" width="400">
</p>

## Features

- **Dashboard**: CPU, memory, network, array, parity, disks, containers and VMs
  on one board. Cards can be moved, resized and collapsed.
- **Resources**: CPU per thread with its history, load, clock and temperature;
  memory split by what holds it (system, VMs, Docker, ZFS cache, page cache);
  the array and pools; every temperature sensor; the machine itself
  (board, BIOS, CPU caches, clock range, virtualization and IOMMU).
- **Docker**: every container with its state, health, CPU, memory, network and
  disk use; logs; start, stop and restart.
- **VMs**: every VM with its icon, state, vCPUs, CPU and memory; start, shut
  down, restart, pause, resume and force off.
- **Disks and SMART**: temperature, usage, spin state and a full SMART report,
  read without waking a sleeping disk.
- **Notifications**: the server's own, unread and archived.
- **Full screen lying down**: a board for each tab, kept on and free of the
  system bars, for a phone on a stand next to the server. Swipe between them, or
  tap the dots in the heading.
- **Several servers**, each paired on its own.
- **Make it yours**: six styles (classic, expressive, glass, terminal, brutal,
  minimal), colour themes, light and dark, compact or comfortable density, and
  how often the figures refresh.
- **App lock** with the phone's fingerprint, face or PIN.
- English and Portuguese.

## Install

### 1. The plugin, on the server

On Unraid 7.0 or newer: **Plugins › Install Plugin**, paste

```
https://github.com/wh3lh01/Unraid-Android-Connector/releases/latest/download/unraid-agent.plg
```

and install. Then open **Settings › User Utilities › Unraid Agent** and choose
*View only* or *Operator* for the phone you are about to pair.

- The agent listens on the server's main address, port 8750. Both can be
  changed on the settings page.
- Paired devices, the certificate and the audit log are kept in
  `/boot/config/plugins/unraid-agent`. Removing the plugin deletes them; phones
  then need to pair again.
- Do not export the flash share publicly: that folder holds the agent's private
  key.

### 2. The app, on the phone

Download `unraid-app-<version>.apk` from the
[latest release](https://github.com/wh3lh01/Unraid-Android-Connector/releases/latest)
and install it (Android 7.0 or newer; allow installs from your browser or file
manager when asked). Every release is signed with the same key, so a new one
installs over the last, with one exception: from the release after 0.11.0
the app's ID is `io.github.wh3lh01.unraidpilot`, so a phone with 0.11.0 or
older installs it as a new app, pairs again and removes the old one. A Google
Play listing is being prepared.

Open the app, tap **Pair** and scan the QR code on the plugin's settings page.

## What a phone may do

| | View only | Operator |
|---|---|---|
| System, array, disks, SMART, notifications | ✓ | ✓ |
| Containers: list, live use | ✓ | ✓ |
| Containers: start, stop, restart, logs | | ✓ |
| VMs: list, live use | ✓ | ✓ |
| VMs: start, shut down, restart, pause, resume, force off | | ✓ |

Editing containers, shares and files, starting the array and powering the
server are out of scope for now.

## Security

- **Pairing**: the QR code carries a code that works once, for five minutes,
  and the fingerprint of the server's certificate. The phone trusts that certificate and nothing else, so
  the connection cannot be intercepted on the network, even without a public
  certificate.
- **Tokens**: each phone gets its own token, kept in Android's encrypted
  storage. Revoke a phone on the settings page and it stops at once.
- **The agent**: authenticates every request before reading it, limits request
  size and attempts, runs commands without a shell and with a timeout, never
  hands secrets or container environment variables to a view-only phone, and
  never reads serial numbers or VM definitions.
- **Audit**: every operator action is written to a persistent log with its
  start and its result.
- **Disks**: SMART is read with `-n standby`, so it never spins a disk up.

## Repository

- `agent/`: the Node.js agent (Fastify). `npm test`, `npm run build`.
- `app/`: the Flutter app. `flutter test` (needs `agent/` built).
- `contract/openapi.json`: the agent's API, checked against the code by the
  tests.
- `plugin/`: the `.plg` template, service script and settings page.
- `tools/build-plugin.mjs`: builds the package and the `.plg`.
- `docs/`: screenshots and the Play Store kit. The pictures are drawn from the
  app with made-up figures: `cd app && flutter test tool/store_assets_test.dart`.

**Releases**: push a tag like `v0.11.0`. The release workflow runs every check
first and publishes nothing if one fails. It needs these repository secrets to
sign the app with one fixed key: `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.

---

Unraid is a trademark of Lime Technology, Inc. This project is not affiliated
with or endorsed by Lime Technology.
