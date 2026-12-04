# Store listing (English, United States)

## App name (30 characters at most)

```
Pilot & Dashboard for Unraid
```

## Short description (80 characters at most)

```
Watch and run your Unraid server live: system, array, Docker and VMs.
```

## Full description (4000 characters at most)

```
Pilot & Dashboard for Unraid puts your Unraid 7 server on your phone, live. A small agent runs on the server as a plugin; your phone pairs with it by scanning a QR code and talks to it directly, over a connection locked to your server's own certificate. There is no account and no cloud service in between.

DASHBOARD
• CPU, memory, network, array, parity, disks, containers and VMs on one board
• Move, resize and collapse the cards

RESOURCES
• CPU per thread with its history, load, clock and temperature
• Memory split by what holds it: system, VMs, Docker, ZFS cache, page cache
• Array and pools, every temperature sensor
• The machine itself: board, BIOS, CPU caches, clock range, virtualization and IOMMU

DOCKER
• Every container with its state, health, CPU, memory, network and disk use
• Logs; start, stop and restart (operator access)

VMS
• Every VM with its icon, state, vCPUs, CPU and memory
• Start, shut down, restart, pause, resume and force off (operator access)

DISKS AND SMART
• Temperature, usage, spin state and the full SMART report, read without waking a sleeping disk

FULL SCREEN, LYING DOWN
• Turn the phone sideways and each tab becomes a full-screen board, kept on and free of the system bars: a status display for a phone on a stand. Swipe from one board to the next.

MAKE IT YOURS
• Six styles, colour themes, light and dark, compact or comfortable, and how often the figures refresh
• App lock with your fingerprint, face or PIN
• Several servers, each paired on its own
• English and Portuguese

SAFE BY DESIGN
• View-only or operator access, chosen per phone on the server
• Every operator action is recorded in an audit log on the server
• Revoke a phone from the server at any time

REQUIREMENTS
Unraid 7.0 or newer with the free Unraid Agent plugin, from github.com/wh3lh01/Unraid-Android-Connector. The phone must be able to reach the server, at home or over your VPN.

Unraid is a trademark of Lime Technology, Inc. This app is not affiliated with or endorsed by Lime Technology.
```

## Category and tags

- Category: **Tools**
- Tags: server monitoring, home server, NAS, Docker, virtual machines

## Data safety

| Question | Answer | Why |
|---|---|---|
| Does the app collect or share user data? | **No** | Nothing leaves the phone except requests to the user's own server, which the developer never receives. |
| Is data encrypted in transit? | Yes | TLS, pinned to the server's certificate. |
| Can users ask for their data to be deleted? | Yes | Removing a server or uninstalling deletes everything the app kept. |

Permissions the app asks for, for the reviewer's notes:

- `CAMERA`: scanning the pairing QR code.
- `INTERNET`, `ACCESS_NETWORK_STATE`: talking to the paired server.
- `USE_BIOMETRIC`, `USE_FINGERPRINT`: the optional app lock.

## App access (for the reviewer)

```
The app shows a home server the user pairs with by QR code. To review it without one, tap "Try the demo" on the first screen (it is also in the menu at the top right): it opens a made-up server, "Tower", with every screen filled in and nothing sent over the network. Starting or stopping its containers and VMs changes only the demo. Turn the phone sideways for the full-screen boards. "Leave the demo" in the server's menu, or Back, returns to the first screen.
```
