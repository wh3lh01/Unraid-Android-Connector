# Privacy policy

*Unraid Pilot & Dashboard*, last updated 4 December 2026.

The app shows and controls an Unraid server that you pair it with. It has no
account, no analytics, no advertising and no server of its own.

## What the app reads and where it goes

- **Your server's figures** (system, array, disks, containers, VMs,
  notifications) come from the agent on the server you paired and are only
  shown on your phone. They are not sent anywhere else.
- **Pairing**: the QR code you scan holds your server's address, a code that
  works once and the fingerprint of its certificate. The app keeps the address,
  the fingerprint and the token the server hands back, in Android's encrypted
  storage on your phone.
- **Camera**: used only while you scan a pairing QR code. No picture is kept or
  sent.
- **Fingerprint, face or PIN**: when you turn on the app lock, Android checks
  it; the app only learns whether the check passed.
- **Your settings** (style, colours, board layout, refresh rate) stay on your
  phone.

The app talks to nobody but the servers you paired, over TLS pinned to each
server's own certificate.

## What the developer receives

Nothing. The developer has no server the app reports to and cannot see your
servers, your figures or your settings.

## Deleting your data

Remove a server in the app, or uninstall the app, and everything it kept for
that server is deleted from your phone. On the server, the plugin's settings
page revokes a phone's access.

## Contact

Questions and requests:
[github.com/wh3lh01/Unraid-Android-Connector/issues](https://github.com/wh3lh01/Unraid-Android-Connector/issues).
