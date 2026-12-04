# Google Play kit

Everything the Play Console asks for, and what is still to decide before the
first upload.

## Ready

| Asset | File | Play's rule |
|---|---|---|
| App icon | [`icon-512.png`](icon-512.png) | 512 × 512 PNG |
| Feature graphic | [`feature-graphic.png`](feature-graphic.png) | 1024 × 500 PNG |
| Phone screenshots | [`../screenshots/phone-*.png`](../screenshots), [`landscape-*.png`](../screenshots) | 2 to 8, 16:9 or 9:16, 320–3840 px |
| Tablet screenshots | [`../screenshots/tablet-*.png`](../screenshots) | optional, 16:10 |
| Store listing text | [`listing.md`](listing.md) | title ≤ 30, short ≤ 80, full ≤ 4000 characters |
| Privacy policy | [`../../PRIVACY.md`](../../PRIVACY.md) | a public URL; use the file's GitHub link |
| Data safety answers | [`listing.md`](listing.md#data-safety) | |
| Signed app bundle | `unraid-app-<version>.aab` on every release | AAB, target API 35 or newer (the app targets 36) |

The pictures are drawn from the app with made-up figures; after a visible
change run `cd app && flutter test tool/store_assets_test.dart` and commit the
new ones.

## To decide before the first upload

1. **Application ID.** The app is `com.example.unraid_app`, and Play refuses any
   `com.example` ID. It has to change (for example to
   `io.github.wh3lh01.unraidpilot`), and an ID can never change once on Play.
   Phones that installed an APK from GitHub cannot update across the change:
   they install the new app once, pair again and remove the old one.
2. ~~**Reviewer access.**~~ Done: the app has a demo mode. Google reviews
   every feature, and a reviewer has no Unraid server to pair with, so Play
   asks for working access under *App content › App access*. A "Try the demo"
   button on the first screen (also in its menu) opens "Tower", a made-up
   server with the screenshots' figures (`app/lib/core/demo.dart`), without any
   network. Paste the text under *App access* in `listing.md`. It ships in the
   first release after 0.11.0.
3. **Name.** "Unraid" is Lime Technology's trademark. Play removes apps whose
   name suggests they are official. A name that puts the product first and the
   trademark after reads as a companion app, such as **Pilot & Dashboard for
   Unraid** (28 characters), and the listing says it is not affiliated.
4. **Developer account.** A personal account opened after November 2023 must
   run a closed test with at least 12 testers for 14 days before it can publish
   to everyone. An organization account (needs a D-U-N-S number) skips that.

## Steps in the Play Console

1. Create the developer account (US$ 25, once) and verify identity.
2. **Create app**: name, default language English (United States), App, Free.
3. **App signing**: let Google sign the app (Play App Signing) and use the key
   the releases are already signed with as the *upload key*. Its SHA-256 is
   `e5:9e:83:82:45:9d:41:1c:72:b3:b9:50:61:95:6f:88:fe:93:dc:8e:16:31:91:87:d7:72:50:9e:45:68:93:ac`.
4. **App content**: privacy policy URL, app access (the demo), ads (none),
   content rating questionnaire (utility, no user content: rated for everyone),
   target audience (18 and over), data safety (answers in `listing.md`),
   government app (no), financial features (none), health (none).
5. **Store listing**: paste `listing.md`, upload the icon, feature graphic and
   screenshots. Category: *Tools*. Contact email and website (this repository).
6. **Testing › Closed testing**: upload the `.aab` from the latest release,
   add the testers' emails, and share the opt-in link with them.
7. After 14 days with 12 testers: **Production** › create release › roll out.

Each later release: push the tag, download the new `.aab` from the GitHub
release and upload it to the track. The version code is 1000 plus the release
workflow's run number, so it always grows.
