<p align="center">
  <img src="Apfelbindung/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" height="128" alt="Apfelbindung Icon">
</p>

<h1 align="center">Apfelbindung</h1>

<p align="center">
  <strong>Your Android phone and your Mac, natively connected.</strong><br>
  A KDE Connect client for macOS. Zero dependencies.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-4.0.1-blue" alt="Version 4.0.1">
  <img src="https://img.shields.io/badge/macOS-14%2B-blue?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9-orange?logo=swift" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/KDE%20Connect-Protocol%20v8-green" alt="Protocol v8">
  <img src="https://img.shields.io/badge/dependencies-zero-brightgreen" alt="Zero Dependencies">
  <img src="https://img.shields.io/badge/license-GPL%20v3-blue" alt="GPL v3">
</p>

<p align="center">
  <strong>Copyright © 2026 Eduardo Grendi Molina</strong><br>
  Based on KonnectMac by Aryaraj Singh (original project)
</p>

---

## A fork of KonnectMac

Apfelbindung is a **fork** of [KonnectMac](https://github.com/aryarajsingh/KonnectMac),
the native KDE Connect client for macOS created by **Aryaraj Singh**. Credit for the original
project, its design, protocol work and original codebase belongs to him.

The 4.x fork work — features, testing, localization, release tooling and documentation — was
primarily authored by **Eduardo Grendi Molina**.

This fork exists because I wanted an app that fits my daily use better: a friendlier UI,
fewer disconnects and features the original project does not cover yet. It is not a
commercial product — it is a personal, open project released under the same GPL v3 license.

> **Migration note:** the fork uses a new bundle identifier (`com.apfelbindung.app`).
> If you were using KonnectMac, uninstall it first (`./uninstall.sh`) and pair your phone
> again on first launch. See **[Migrating from KonnectMac](docs/migration-from-konnectmac.md)**.

## Why "Apfelbindung"?

**Apfel** (apple) + **Verbindung** (connection). The *-bindung* comes from *Verbindung*,
and the *fel* in *Apfel* echoes the *Ver-* sound, so the two words blend into one name that
reads as "apple connection". A small nod to KDE Connect's German roots and to the Apple
ecosystem.

## What is Apfelbindung?

Apfelbindung is a **native macOS menu bar app** that connects your Android phone to your Mac
over the [KDE Connect](https://kdeconnect.kde.org/) protocol. It works with the official KDE
Connect Android app (v1.34+) from
[Google Play](https://play.google.com/store/apps/details?id=org.kde.kdeconnect_tp) and
[F-Droid](https://f-droid.org/packages/org.kde.kdeconnect_tp/), and speaks protocol v8 with
KDE Connect desktop peers.

No Electron. No web views. No third-party dependencies. Pure Swift + AppKit + SwiftUI,
macOS 14 (Sonoma) or later.

## What's new in 4.0.1

- Copyright attribution leading with **Eduardo Grendi Molina** in the README and the in-app
  **About** tab, while retaining credit for the original
  [KonnectMac](https://github.com/aryarajsingh/KonnectMac) project by **Aryaraj Singh**.
- Includes the remote capability gating (unsupported features are grayed out with the localized
  **Not supported** message) and the in-app **Mock phone request** harness for the
  Android-compatible Run Commands protocol.
- Version, documentation and release metadata refreshed to `4.0.1`.

## Features (4.0.1)

| Area | What it does |
|------|--------------|
| **Multi-device** | Lists paired and discovered devices with connection state and battery; select an active device; notifications, SMS, plugin toggles, commands, and settings are independent per device |
| **Notifications & calls** | Mirror phone notifications and images, per-app receive filters, notification history, phone actions, inline reply, OTP detection; call alerts with media pause/resume; loop-safe experimental Mac→phone notifications (off by default, limited to the test notification and file-received alerts; incoming phone notifications are recorded by the loop guard and never mirrored back) |
| **SMS & MMS** | Per-device conversations and threads, sending, delivery failure state with retry/discard, mark read, incoming MMS attachment download with progress/cancel/retry, open/save; outbound MMS attachments are out of scope |
| **Clipboard** | Text plus file/image clipboard sync (`kdeconnect.clipboard.file`), separate per-device send/receive controls, size/error handling |
| **File transfer** | Encrypted TLS payload transfer with progress, cancel, retry, cleanup, checksum verification; drag onto the menu bar icon, quick action, or Services |
| **Remote input & presenter** | Mousepad, remote keyboard, presenter red-dot/laser pointer overlay and slide/fullscreen/escape/zoom keys, presenter window with local exit, digitizer (pen/tablet), Input Sharing with kill switch (requires a compatible desktop KDE Connect client; current Android clients lack `shareinputdevices` so the toggle is grayed out with the localized unsupported message); Accessibility/Input Monitoring permission gating and screensaver inhibit |
| **Media & volume** | Control the Mac's media player from the phone and show now-playing (Android-compatible `playerList`/`pos`/action flow); remote phone player discovery, selection and controls; Mac system volume/mute via CoreAudio (`sinkList`) and remote phone volume streams |
| **Remote commands** | Android-compatible Run Commands protocol (`kdeconnect.runcommand` JSON-string `commandList` + `canAddCommand`, `request` `requestCommandList`/`stop`/`setup`/`key`, `output` `commandStarted`/chunked 5-line `commandOutput`/`commandFinished` with integer id and exit code); user-managed command list run directly with `Process` (no shell interpolation), confirmation dialog for sensitive commands, stdout/stderr/exit code output, unknown-command rejection; in-app **Mock phone request** card with safe/confirmation samples and one-click simulation through the same handler path as Android |
| **Find, lock, connectivity, contacts** | Find phone; find this Mac (loud sound + visual alert + temporary volume raise/restore); lock Mac/phone; connectivity report (network type/signal); contacts sharing and contact-name enrichment in SMS/notifications |
| **SFTP (optional)** | Optional `sshfs`/macFUSE integration for SFTP sessions requested from a paired device; incoming session details are stored as pending and mounted only after an explicit local **Mount** action, using the validated session port; confined mount directory, memory-only credentials, clear missing-`sshfs` state, no in-app SFTP server |
| **Battery, ping, direct connect** | Battery level and low-battery alerts, bidirectional ping, connect-by-IP for Tailscale/VLANs, reconnect/backoff and sleep/wake recovery |
| **Onboarding, updates, localization** | Permission onboarding (Notifications, Android 15 OTP, Accessibility, Input Monitoring, Contacts, Screen Recording note, identity, launch at login, Tailscale); on-demand GitHub Releases update check/download restricted to GitHub release hosts, requiring a published SHA-256 checksum verified before **Open Installer** is enabled; 8-language string catalog (Español, English, Français, Deutsch, Português, Italiano, 日本語, 简体中文) with **System** default, a Settings language picker, immediate switch without restart across open windows/menu bar/alerts/dynamic text, a wrapping Preferences category bar that keeps all categories visible in every language (including `zh-Hans`), and English fallback; original Apfelbindung branding |

See **[docs/user-guide.md](docs/user-guide.md)** for how to use each feature and
**[docs/privacy.md](docs/privacy.md)** for data handling.

## KDE Connect parity (4.0.1)

Apfelbindung implements **24 of the 25 feature areas** exposed by the KDE Connect desktop
client in code; one area is not applicable on macOS. Real-device end-to-end verification and
release items remain pending/blocked as listed in [ROADMAP.md](ROADMAP.md):

- ✅ Implemented in code: notification mirroring, SMS/MMS attachments, calls, clipboard (text,
  files and images), file transfer, ping, battery, find my phone, find this device, lock
  device, connectivity report, contacts, remote input (mousepad/keyboard), presenter, media
  control (MPRIS), media remote, system volume, remote system volume, run commands, SFTP
  (optional `sshfs`), digitizer, send notifications (**experimental**, off by default, limited
  to the test notification and file-received alerts), screensaver inhibit, input sharing.
- ✅ Extras implemented: clipboard files/images, SMS delivery/read state, transfer robustness,
  per-device plugin state.
- ✅ Protocol/transport: protocol v8 identity and pairing verification key, v8 pre-TLS
  connection packet write/validation, multi-device state/UI, capability lists derived from the
  plugin registry (audited by tests), fresh TLS identity per connection, reconnect/backoff,
  certificate pinning enforced at the TLS connection boundary before identity/packet dispatch,
  pairing confirmations bound to the confirmed certificate, and pairing timestamp/replay
  protections.
- ✅ Remote capability negotiation: `incomingCapabilities`/`outgoingCapabilities` from identity
  are stored on the device (last known set persisted per paired device); unsupported plugin
  rows/toggles, overview cards/quick actions, Messages, Commands, Remote Input, Presenter
  window and menu-bar/sidebar actions are grayed out/disabled with **Not supported** and the
  localized message “This feature is not supported by the KDE Connect client on the other
  machine.” (Spanish: “Esta función no es compatible con el cliente de KDE Connect de la otra
  máquina.”) in all 8 languages. Input Sharing is explicitly gated on remote
  `kdeconnect.shareinputdevices`/`.request` support so it is grayed out on current Android
  clients; `sendnotifications` requires remote incoming `kdeconnect.notification`;
  `remotesystemvolume` delegates to `systemvolume`; unknown capabilities are never grayed out.
- ❌ Not applicable on macOS: virtual monitor.

See **[ROADMAP.md](ROADMAP.md)** for the full area-by-area status, evidence status, and the
honest list of blocked/pending release items. Pairing edge-case hardening (issue #3) is
implemented and logic-tested; the final repeated-pairing retest with a real Android phone is
still pending, not passed. No real Linux desktop peer has been confirmed for pairing, and the
full Android real-device E2E matrix remains pending; the exhaustive per-plugin/per-control checklist is in [docs/e2e-test-guide.md](docs/e2e-test-guide.md).

## Download and install

📦 Public releases: **[github.com/rockmadehome/Apfelbindung/releases](https://github.com/rockmadehome/Apfelbindung/releases)**

> **Unsigned build:** Apfelbindung 4.0.1 is **ad-hoc signed and not notarized** (signing and
> notarization are excluded by the current user decision). macOS Gatekeeper will warn on first
> install and first launch. Follow **[Installing an unsigned build](docs/unsigned-install.md)**
> for the exact steps, including how to verify the SHA256 checksum. Building locally with
> `./build-pkg.sh` produces `Apfelbindung-4.0.1.pkg` (**3,472,020 bytes**, 3.3 MB, SHA-256
> `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`) + `Apfelbindung-4.0.1.pkg.sha256`;
> `v4.0.1` is the current release (title **Apfelbindung 4.0.1**) at
> [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1),
> with four assets: `Apfelbindung-4.0.1.pkg` + `Apfelbindung-4.0.1.pkg.sha256` (default arm64)
> and `Apfelbindung-4.0.1-universal.pkg` + `Apfelbindung-4.0.1-universal.pkg.sha256`. The
> previous major release `v4.0.0` remains published at
> [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0).

A Homebrew cask definition is available in the repository at
[`Casks/apfelbindung.rb`](Casks/apfelbindung.rb) for version 4.0.1 with SHA-256
`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641` (matching
`Apfelbindung-4.0.1.pkg.sha256`; `ruby -c`, `brew style` and the offline Homebrew auditor pass
with `AUDIT OK`). The `v4.0.1` GitHub Release includes the arm64 package referenced by the
cask, but the cask itself is **not published** to a tap or Homebrew Cask: tap
publication/submission is manual and blocked until a signed and notarized release exists. See
**[docs/homebrew-cask.md](docs/homebrew-cask.md)**.

## Setup

### Requirements

- macOS 14 (Sonoma) or later. The default build and `.pkg` are **Apple Silicon (`arm64`) only**; Intel Macs require the manual universal build (`BUILD_ARCHS=universal ./build-pkg.sh` → `Apfelbindung-4.0.1-universal.pkg`). macOS 26 warns that `x86_64` components will soon be deprecated, and Intel hardware verification is blocked/unavailable.
- [KDE Connect](https://play.google.com/store/apps/details?id=org.kde.kdeconnect_tp) v1.34+ on
  your Android phone (or a compatible KDE Connect desktop/device).
- Both devices on the same Wi-Fi network, or connected through
  [Tailscale](https://tailscale.com/) / direct IP.

### Getting started

1. **Install** Apfelbindung and KDE Connect on your phone.
2. **Launch** Apfelbindung — the onboarding wizard walks you through Notifications, Android 15
   OTP visibility, optional permissions, secure identity, Launch at Login, and optional
   Tailscale IP. Choose the interface language in **Settings → General → Language** (**System**
   by default, or any of 8 languages; applied immediately without restart).
3. **Pair** — your phone appears automatically in the menu bar popover or main window; click
   **Pair** and verify that the security key matches on both sides. Use **Settings → Devices →
   Connect by IP** if UDP discovery is blocked.
4. **Use it** — look for the apple-with-waves icon in the menu bar; open the main window for
   devices, notifications, messages, commands, remote input, and settings.

See **[docs/user-guide.md](docs/user-guide.md)** for feature details and
**[docs/faq.md](docs/faq.md)** for troubleshooting.

### OTP/SMS visibility (Android 15+)

Android 15 hides sensitive notification content from third-party apps. To enable OTP/SMS
visibility for KDE Connect:

```bash
adb shell appops set org.kde.kdeconnect_tp RECEIVE_SENSITIVE_NOTIFICATIONS allow
```

Reboot the phone afterwards. The onboarding wizard covers this step and the alternative
(enabling/disabling enhanced notifications) too. See
[Notifications and clipboard](docs/notifications-and-clipboard.md) for per-app controls,
clipboard restrictions, and verification steps.

### Permissions at a glance

| Permission | Used for | Optional? |
| --- | --- | --- |
| Local Network | Discovery/connection over LAN/Tailscale | Needed for network features |
| Notifications | Mirrored phone notifications and call alerts | Yes; app remains usable |
| Accessibility | Remote mousepad/keyboard, presenter, digitizer, input sharing | Yes; gated with clear UI state |
| Input Monitoring | Listen-only event tap for Input Sharing only | Yes; only needed for Input Sharing |
| Contacts | vCard sharing and contact-name enrichment | Yes; numbers are shown without it |
| Screen Recording | Optional status for presenter screen preview | Yes; not required for core presenter keys |

Explicit **Request Access / Request Input Monitoring** buttons activate the app, trigger the macOS Accessibility/PostEvent or Input Monitoring request prompt, refresh status, and open the matching System Settings pane if access is still not granted; nothing prompts automatically at launch. Full details are in **[docs/privacy.md](docs/privacy.md#permissions)**.

## How it works

```
Mac                              Phone
 │                                 │
 ├──── UDP broadcast (1716) ─────► │  Discovery
 │ ◄──── TCP connect ─────────────┤  Phone connects to the Mac (TCP 1716–1764)
 │                                 │
 ├──── v8 pre-TLS connection ────► │  targetDeviceId + targetProtocolVersion (validated)
 ├──── TLS handshake ────────────► │  Encrypted channel (self-signed certs, fresh identity)
 │ ◄──── Identity exchange ───────┤  Both sides identify capabilities
 │                                 │
 ├──── Pair request ─────────────► │  SHA256 verification key (+ v8 timestamp)
 │ ◄──── Pair accept ─────────────┤  Certificate pinned; timestamps/replay checked
 │                                 │
 │ ◄═══ Encrypted JSON packets ══► │  Notifications, SMS, clipboard, files, input...
```

## Security and privacy

- **End-to-end TLS** on every channel (main connection, file transfers, icon downloads)
- **Peer authentication at the connection boundary:** the pinned peer certificate is validated
  at the TLS handshake before identity delivery, `onTLSReady`, or packet dispatch; outgoing
  paired connections fail closed immediately after handshake; incoming connections are
  authorized only after certificate validation, and unpaired connections may only complete
  pairing. Non-identity packets are held/rejected until peer auth is resolved, and plugin
  dispatch requires a current, TLS-established, certificate-pinned paired connection.
- **Provisional discovery identity:** pre-TLS and UDP identity never disconnect/replace an
  authenticated session or persist device name/type; persistence happens after pin auth or
  completed pairing. Pairing acceptance is bound to the exact certificate shown/sent, and the
  certificate is pinned before `pair=true` is sent.
- **v8 pre-TLS connection packet** written and validated; pairing timestamps checked, with
  replay/stale-packet rejection covered by logic tests
- **Fresh TLS identity per connection** — avoids failed handshakes after the Mac sleeps
- **App-specific keychain** — no login keychain prompts
- **No shell execution for remote commands**, SFTP credentials memory-only and passed to
  `sshfs` via stdin, mounts confined under Application Support; incoming SFTP sessions are
  stored pending and never auto-mounted; the validated session port is passed to `sshfs`
- **Contacts consent is local-only:** remote contact requests never trigger the macOS Contacts
  prompt; without local permission they receive an empty response.
- **Updates fail closed:** downloads and redirects are restricted to GitHub release hosts; a
  published `.sha256` is required and verified before **Open Installer** is enabled; actual
  received size is enforced against the package limit.
- **Local network only:** traffic stays on LAN/Tailscale; no Apfelbindung cloud, no telemetry,
  no analytics, no crash reporting; update checks happen only when you press **Check Now**
- **Redacted logs:** OTP codes, SMS/notification text, contact names/numbers, clipboard
  contents, and secrets are redacted before writing the local rotating log; pairing
  verification keys/timestamps, raw shared URLs (only scheme/host is logged), and invalid
  packet previews are never logged; the log directory/file use `0700`/`0600` permissions

See **[docs/privacy.md](docs/privacy.md)** for the complete privacy note (local data paths,
logs, permissions, SFTP, experimental notifications, update API).

## Documentation

| Document | Contents |
| --- | --- |
| [User guide](docs/user-guide.md) | Install, onboarding, pairing, every feature, settings, uninstall |
| [FAQ and troubleshooting](docs/faq.md) | Common problems and known 4.0.1 limitations |
| [Migrating from KonnectMac](docs/migration-from-konnectmac.md) | Uninstall, new bundle ID, re-pair steps, 3.x upgrade note |
| [Privacy](docs/privacy.md) | Network traffic, local data, logs, permissions, experimental features |
| [Installing an unsigned build](docs/unsigned-install.md) | Gatekeeper steps and checksum verification |
| [Homebrew cask](docs/homebrew-cask.md) | Cask contents, local validation, manual tap/submission (blocked until signed+notarized) |
| [Notifications and clipboard](docs/notifications-and-clipboard.md) | Notification filters, Android 15 OTP, clipboard text/files, verification table |
| [Exhaustive E2E test guide](docs/e2e-test-guide.md) | Per-plugin/per-control real-device checklist, guided session blocks, alert/error states and 8-language checks |
| [ROADMAP.md](ROADMAP.md) | Full parity matrix, protocol gaps, release readiness and honest gaps |

## Build from source

### Requirements

- macOS 14 (Sonoma) or later
- Xcode 15+ (with Command Line Tools) and Swift 5.9+

### Build

**Option A — Xcode (recommended)**

1. Open `Apfelbindung.xcodeproj` in Xcode
2. Select the **Apfelbindung** scheme → **Debug** or **Release** configuration
3. Press **Cmd+B**

**Option B — Command line**

Debug build:

```bash
xcodebuild -project Apfelbindung.xcodeproj -scheme Apfelbindung -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

Release build:

```bash
xcodebuild -project Apfelbindung.xcodeproj -scheme Apfelbindung -configuration Release build CODE_SIGNING_ALLOWED=NO
```

### Run

**From Xcode:** press **Cmd+R**.

**From the command line:** after building Release, locate and open the app:

```bash
BUILT=$(xcodebuild -project Apfelbindung.xcodeproj -scheme Apfelbindung -configuration Release -showBuildSettings 2>/dev/null | grep -m1 'BUILT_PRODUCTS_DIR' | awk '{print $3}')
open "$BUILT/Apfelbindung.app"
```

Or copy it to `/Applications` for regular use:

```bash
BUILT=$(xcodebuild -project Apfelbindung.xcodeproj -scheme Apfelbindung -configuration Release -showBuildSettings 2>/dev/null | grep -m1 'BUILT_PRODUCTS_DIR' | awk '{print $3}')
cp -R "$BUILT/Apfelbindung.app" /Applications/
open /Applications/Apfelbindung.app
```

### Tests

The current logic test suite is run with:

```bash
./Tools/LogicTests/run.sh
```

It compiles the pure-logic sources with `swiftc` and runs the checks; the latest local run
(2026-12-15, S18 review-fix pass) is **2505/2505 checks passed** (`RESULT: GREEN — all checks passed`). The XCTest
target (`ApfelbindungTests`, shared scheme test action) is run with:

```bash
xcodebuild test \
  -project Apfelbindung.xcodeproj \
  -scheme Apfelbindung \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

The latest local run is **120 tests, 0 failures** (`** TEST SUCCEEDED **`). The CI
workflow [`.github/workflows/build.yml`](.github/workflows/build.yml) runs the logic tests,
the XCTest suite, a Debug build, and a Release build with `CODE_SIGNING_ALLOWED=NO`. The
remote GitHub Actions workflow has not been run on GitHub in this working branch (no push).
The independent security review (S17) and QA review (S16) findings were fixed in S18 with
regression tests; the post-S18 independent security re-review is recorded as **PASS with no
open Critical/High findings**, and QA's post-S18 static re-review verified F-01…F-08 fixed and
F-09 fixed except one Low `.gitignore` residual (resolved in S22: `*.pkg.sha256` is ignored).
QA still does not recommend closure until the real-device E2E matrix is executed; that matrix
is pending user execution ([docs/e2e-test-guide.md](docs/e2e-test-guide.md)).

### Create a local `.pkg` installer

```bash
./build-pkg.sh
```

The default build is **Release for `arm64` only** (`ARCHS=arm64`, `VALID_ARCHS=arm64`,
`ONLY_ACTIVE_ARCH=NO`), so the default package does not include Intel `x86_64` components that
macOS 26 marks as soon-to-be-deprecated. The script verifies the produced binary with `lipo`
and generates `Apfelbindung-4.0.1.pkg` and `Apfelbindung-4.0.1.pkg.sha256` in the repository
root. The version comes from `MARKETING_VERSION` (4.0.1) in the Xcode project, so the package
name, package metadata (`PackageInfo`/`Distribution`), and version shown in the app match.

The current 4.0.1 local arm64 build (2026-12-15) produced `Apfelbindung-4.0.1.pkg`
(**3,472,020 bytes**, 3.3 MB) with SHA-256
`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`;
`shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256` prints `Apfelbindung-4.0.1.pkg: OK`. Its
binary reports `lipo -archs` = `arm64`; `Info.plist` reports `CFBundleShortVersionString` =
`4.0.1` and `CFBundleVersion` = `1`; package metadata (`PackageInfo` and `Distribution`)
reports version `4.0.1`, with `hostArchitectures="arm64"` in `Distribution`; the app contains all 8
`CFBundleLocalizations` (`en`, `es`, `fr`, `de`, `pt`, `it`, `ja`, `zh-Hans`) and 8 `.lproj`
folders each with packaged `Localizable.strings` (843 keys) and `InfoPlist.strings`. Codesign
verifies the app as ad-hoc signed while `pkgutil --check-signature` reports no package
signature (unsigned expected). The extracted app passed an isolated arm64 launch smoke test
(temporary `HOME`/`CFFIXED_USER_HOME`, process alive over 4 s, zero stdout/stderr, log written
only in the isolated home, terminated cleanly, no leftover process).
The previous published 4.0.0 local arm64 build produced `Apfelbindung-4.0.0.pkg`
(**3,470,908 bytes**, 3.3 MB) with SHA-256
`cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1` and passed its own
checksum, metadata (`4.0.0`, `hostArchitectures="arm64"`) and isolated launch smoke checks.

Verify the default artifact and install:

```bash
lipo -archs "$(xcodebuild -project Apfelbindung.xcodeproj -scheme Apfelbindung -configuration Release -showBuildSettings 2>/dev/null | grep -m1 'BUILT_PRODUCTS_DIR' | awk '{print $3}')/Apfelbindung.app/Contents/MacOS/Apfelbindung"
shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256
sudo installer -pkg Apfelbindung-4.0.1.pkg -target /
```

`lipo -archs` must report only `arm64` for the default package; the checksum check must print
`Apfelbindung-4.0.1.pkg: OK`. The `.pkg` is unsigned (ad-hoc app) and requires the Gatekeeper
steps in **[Installing an unsigned build](docs/unsigned-install.md)**.

**Optional manual universal build (Intel):** `BUILD_ARCHS=universal ./build-pkg.sh` (or
`BUILD_ARCHS="arm64 x86_64" ./build-pkg.sh`) builds both slices, verifies `x86_64 arm64` with
`lipo`, and writes the distinct `Apfelbindung-4.0.1-universal.pkg` (**6,580,249 bytes**, 6.3 MB,
SHA-256 `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`) +
`Apfelbindung-4.0.1-universal.pkg.sha256` without overwriting the default arm64 artifact (the
arm64 package checksum remains
`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`). The 4.0.1 universal build
verified checksum `OK`, `lipo -archs` = `x86_64 arm64`, `Info.plist` version `4.0.1` (build `1`),
`Distribution` version `4.0.1` with `hostArchitectures="arm64,x86_64"`, all 8 localizations with
843 keys each, and an isolated Rosetta `x86_64` launch smoke (`arch -x86_64`: alive over 4 s,
zero stdout/stderr, log only in the isolated home, terminated cleanly, no leftover process). It
is an explicit manual opt-in only; macOS 26 warns that `x86_64` components are being deprecated
and real Intel hardware smoke remains blocked/unverified.

### Validate the Homebrew cask locally

```bash
ruby -c Casks/apfelbindung.rb
brew style Casks/apfelbindung.rb
```

See **[docs/homebrew-cask.md](docs/homebrew-cask.md)** for the offline audit command and
manual tap/submission instructions.

## Release status (4.0.1)

As of the `4.0.1` release (2026-12-15), the following release status and caveats apply:

- **Release status:** `v4.0.1` is the current release (title **Apfelbindung 4.0.1**) at
  [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1),
  with four assets: `Apfelbindung-4.0.1.pkg` + `Apfelbindung-4.0.1.pkg.sha256` (default arm64)
  and `Apfelbindung-4.0.1-universal.pkg` + `Apfelbindung-4.0.1-universal.pkg.sha256`. The
  previous major release `v4.0.0` remains published at
  [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0).
  Local build artifacts stay intentionally untracked in git (and `.gitignore` covers
  `.build/`, `*.pkg`, `*.pkg.sha256`, `*.profraw`).
- **Signing/notarization excluded by user decision (2026-12-14):** the app is ad-hoc signed,
  the `.pkg` is unsigned and not notarized. Gatekeeper warnings are expected; see
  [Installing an unsigned build](docs/unsigned-install.md).
- **Real-device E2E pending:** the full Android real-device matrix (including repeated pairing
  issue #3 retest, two-phone multi-device checks, optional/experimental features and the
  8-language switch) and any real Linux-desktop peer pairing are pending, not reported as
  passed. The exhaustive checklist is [docs/e2e-test-guide.md](docs/e2e-test-guide.md); the
  story-level status record is `.companion/local/reports/e2e-4.0.md`. The logic/XCTest suites
  cover protocol/policy gates and localization keys, but they do not replace the phone E2E run.
- **Default arm64; Intel blocked/deprecated:** the default build/package is `arm64`-only by
  user decision (2026-12-15) to avoid the macOS 26 warning that Intel (`x86_64`) components are
  being deprecated. No Intel Mac is available, so Intel hardware smoke is unexecuted/blocked.
  `BUILD_ARCHS=universal ./build-pkg.sh` remains a documented manual opt-in producing
  `Apfelbindung-4.0.1-universal.pkg` (verified: **6,580,249 bytes**, 6.3 MB, SHA-256
  `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`, `lipo -archs` =
  `x86_64 arm64`, `Distribution` version `4.0.1` with `hostArchitectures="arm64,x86_64"`,
  8 localizations × 843 keys, isolated Rosetta `arch -x86_64` launch smoke alive >4 s with
  zero stdout/stderr and clean termination). The arm64 checksum stayed
  `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641` after the universal
  build. Real Intel hardware smoke remains blocked/unverified.
- **Homebrew cask publication manual/blocked:** `Casks/apfelbindung.rb` is in the repository
  for `4.0.1` (matching `MARKETING_VERSION`) with SHA-256
  `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`, matching
  `Apfelbindung-4.0.1.pkg.sha256`. `ruby -c` prints `Syntax OK`, `brew style` reports no
  offenses, and the offline Homebrew auditor returns `AUDIT OK`. The previous 4.0.0 cask used
  SHA-256 `cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1`, matching
  `Apfelbindung-4.0.0.pkg.sha256`. The `v4.0.1` GitHub Release contains the matching arm64
  package, but no tap or Homebrew Cask submission exists; tap publication is a manual
  maintainer step and official Homebrew Cask submission is blocked until a signed and
  notarized build exists.
- **Review findings fixed; re-review recorded:** S17 security review findings were fixed in
  S18 and the post-S18 independent security re-review is recorded as **PASS, no open
  Critical/High**; S16 QA findings were fixed in S18 and QA's post-S18 static re-review verified
  F-01…F-08 fixed and F-09 with one Low `.gitignore` residual (now fixed in S22). QA still
  recommends not closing until the real-device E2E matrix runs. Documented security residuals
  R-01 (saved local paths in logs), R-02 (unbounded discovery-driven outbound attempts) and R-03
  (SFTP first-mount TOFU) remain open/low in `.companion/local/reports/security-4.0.md`.
- **Tests/CI:** 2505/2505 logic checks and 120 XCTest tests pass locally; `build.yml` runs
  logic tests + XCTest + Debug/Release builds with signing disabled. The remote GitHub
  Actions workflow run for this release has not been verified locally. The current 4.0.1
  local arm64 package is
  `Apfelbindung-4.0.1.pkg` (**3,472,020 bytes**, 3.3 MB) with
  `shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256` → `Apfelbindung-4.0.1.pkg: OK`, SHA-256
  `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`, `lipo -archs` =
  `arm64`, `Info.plist` version `4.0.1` (build `1`), package metadata version `4.0.1`,
  `hostArchitectures="arm64"`, 8 packaged locales with 843 keys each, ad-hoc app signature
  valid, unsigned package, and isolated arm64 launch smoke passed. The optional universal
  `Apfelbindung-4.0.1-universal.pkg` (**6,580,249 bytes**, 6.3 MB) has SHA-256
  `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`, `lipo -archs` =
  `x86_64 arm64`, `hostArchitectures="arm64,x86_64"`, 8 locales × 843 keys, and passed an
  isolated Rosetta `x86_64` launch smoke; real Intel hardware remains unverified. The
  published 4.0.0 local arm64 build was `Apfelbindung-4.0.0.pkg` (**3,470,908 bytes**,
  3.3 MB) with SHA-256
  `cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1` (`Apfelbindung-4.0.0.pkg: OK`).

Releases are built locally on a Mac with `./build-pkg.sh`. The repository ships
[`.github/workflows/release.yml`](.github/workflows/release.yml) as a **manual,
artifact-only fallback**: from *Actions → Release → Run workflow* it builds the `.pkg`,
verifies the checksum, and uploads both files as a workflow artifact without publishing a
release. Publishing a release/tag or uploading assets is a separate manual maintainer step;
`./build-pkg.sh` does not push, tag, or publish anything.

<details>
<summary><strong>Architecture</strong></summary>

```
Apfelbindung/
├── ApfelbindungApp.swift         — Entry point, menu bar, onboarding, single instance
├── OnboardingView.swift          — First-launch setup wizard and permissions
├── PreferencesView.swift         — Settings: General, Devices, Plugins, Permissions, Updates, Privacy, About
├── MenuBarView.swift             — Menu bar popover and device list
├── MainView.swift                — Main window with device sidebar and sections
├── NotificationPanelView.swift   — Notification views
├── Info.plist / InfoPlist.xcstrings / Localizable.xcstrings — Metadata and 8-language catalog
├── Core/
│   ├── NetworkPacket.swift       — JSON packet serialization
│   ├── Config.swift              — UserDefaults, identity, per-device plugin settings
│   ├── LocalizationSupport.swift / LocalizationManager.swift — 8-language selection, runtime lookup and immediate switching
│   ├── Device.swift / DeviceManager.swift — Discovery, TLS connections, pairing, per-device plugins
│   ├── PluginManifest.swift / PluginRegistry.swift — Manifest, capabilities and plugin factories
│   ├── CertificateManager.swift  — TLS certificate generation, keychain and pinning data
│   ├── PairingPolicy.swift       — v8 timestamps, replay protection and pinning decisions
│   ├── ConnectionPacket.swift    — v8 pre-TLS connection packet
│   ├── PayloadTransfer.swift     — TLS payload transfers (progress, cancel, retry, checksum)
│   ├── SMSStore.swift / ContactsService.swift / RunCommandStore.swift / SystemState.swift
│   ├── UpdateChecker.swift       — GitHub Releases API, download, SHA-256 verification
│   ├── SFTPService.swift / OutgoingNotificationService.swift
│   ├── MediaRemoteController.swift / CoreAudioController.swift / LockScreenController.swift
│   ├── InputEventController.swift / InputCaptureController.swift / AccessibilityPermission.swift
│   ├── Logger.swift              — Redacting rotating file logger
│   └── NotificationStore.swift
├── Network/
│   ├── UDPDiscovery.swift        — BSD socket UDP broadcast (port 1716)
│   ├── LanServer.swift           — BSD socket TCP server (1716–1764)
│   ├── KDEConnection.swift       — TLS connection lifecycle and v8 packet validation
│   └── VerificationKeyHelper.swift — SHA256 pairing verification
├── Pairing/
│   └── PairingHandler.swift      — Pairing UI/state bridge
├── Plugins/
│   ├── PluginProtocol.swift
│   ├── PingPlugin.swift / BatteryPlugin.swift / NotificationPlugin.swift
│   ├── TelephonyPlugin.swift / SMSPlugin.swift / ClipboardPlugin.swift
│   ├── FindMyPhonePlugin.swift / FindThisDevicePlugin.swift / SharePlugin.swift
│   ├── ContactsPlugin.swift / LockDevicePlugin.swift / ConnectivityReportPlugin.swift
│   ├── RunCommandPlugin.swift / MediaControlPlugin.swift / MediaRemotePlugin.swift
│   ├── SystemVolumePlugin.swift / RemoteSystemVolumePlugin.swift
│   ├── ScreensaverInhibitPlugin.swift / MousepadPlugin.swift / RemoteKeyboardPlugin.swift
│   ├── PresenterPlugin.swift / DigitizerPlugin.swift / InputSharingPlugin.swift
│   ├── SFTPPlugin.swift / SendNotificationsPlugin.swift
├── Views/
│   ├── DeviceOverviewView.swift / DeviceSwitcherView.swift / PluginSettingsViews.swift
│   ├── MessagesView.swift / CommandsView.swift / RemoteInputView.swift
│   ├── PresenterWindow.swift / PermissionsView.swift / UpdatesView.swift
│   ├── PrivacyView.swift / DesignSystem.swift / SystemMediaControl.swift
└── Resources/                    — AppIcon, MenuBar icons, About icon, accent color
Tools/LogicTests/                 — Standalone swiftc logic test runner (`run.sh`)
Casks/apfelbindung.rb             — Homebrew cask definition (not published)
docs/                             — User guide, FAQ, migration, privacy, unsigned install, cask, clipboard, exhaustive E2E guide
Installer/                        — Legacy installer component/distribution scripts
build-pkg.sh                      — arm64 Release .pkg + SHA-256 builder (universal manual opt-in)
```

</details>

<details>
<summary><strong>Tech stack</strong></summary>

| Component | Choice | Why |
|-----------|--------|-----|
| Language | Swift 5.9+ | Native, fast, type-safe |
| UI | SwiftUI + AppKit | SwiftUI for views, AppKit for menu bar and windows |
| Networking | BSD sockets | Network.framework cannot do TLS startTLS |
| TLS | SecureTransport | Ships with macOS, no dependencies |
| Certificates | openssl CLI + Keychain | Self-signed RSA-2048, app-specific keychain |
| Media control | MediaRemote (private) | Guarded dynamic loading with graceful unavailable state |
| System volume | CoreAudio | Default output device volume/mute and stream control |
| Updates | URLSession + GitHub Releases API | No third-party dependency, on-demand checks, SHA-256 verification |
| Localization | String Catalog (`Localizable.xcstrings`) | 8 languages (en/es/fr/de/pt/it/ja/zh-Hans), System default, in-app picker with immediate switch, English fallback |
| Tests | Swift logic runner + XCTest + GitHub Actions | Fast, no phone or secrets required |

</details>

## Branches

| Branch | Purpose |
|--------|---------|
| `stable` | Production releases |
| `beta` | Testing builds |
| `alpha` | Active development |

## Credits

- **Eduardo Grendi Molina** — 4.x fork work: features, testing, localization, release tooling
  and documentation.
- **[KonnectMac](https://github.com/aryarajsingh/KonnectMac)** — the original project by
  **Aryaraj Singh**, which this fork is based on.
- **[KDE Connect](https://kdeconnect.kde.org/)** — the protocol and the reference
  implementations (`kdeconnect-kde`, `kdeconnect-android`).

If the original project is useful to you, consider supporting its author:
[github.com/sponsors/aryarajsingh](https://github.com/sponsors/aryarajsingh).

## License

Apfelbindung is released under the [GNU General Public License v3.0](LICENSE), the same
license as the original project.

Copyright © 2026 Eduardo Grendi Molina.
Based on KonnectMac, Copyright © 2026 Aryaraj Singh (original project).

### What GPL v3 allows and requires

GPL v3 **allows** you to use, study, modify, rename and redistribute the software, even
commercially. It also **allows** publishing a fork under a different name. In return it
**requires** you to:

- keep the GPL v3 license in the fork and make the source available;
- preserve copyright notices and acknowledge the original authorship;
- state what was changed relative to the original;
- avoid using the original author's name or trademarks to endorse the fork (hence the
  rename to Apfelbindung).

This fork is **not commercialized**: it is published for free and without profit. That is a
personal choice, not a license obligation.

---

<p align="center">
  Built with care for the Mac.
</p>
