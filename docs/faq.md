# FAQ and troubleshooting

This page addresses common installation, pairing, permission, feature, and privacy questions
for Apfelbindung 4.0.1. For a feature walkthrough see the [User guide](user-guide.md); for data
handling see [Privacy](privacy.md).

### What's new in 4.0.1?

Apfelbindung 4.0.1 updates the copyright attribution to lead with **Eduardo Grendi Molina**
(README and in-app **About** tab) while keeping the original
[KonnectMac](https://github.com/aryarajsingh/KonnectMac) project by **Aryaraj Singh** credited.
It also includes the remote capability gating (unsupported features are grayed out with the
localized **Not supported** message) and the Android-compatible Run Commands protocol with the
in-app **Mock phone request** harness. Package names, metadata and documentation report version
`4.0.1`; `v4.0.1` is the current release (title **Apfelbindung 4.0.1**) at
[github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1)
with `Apfelbindung-4.0.1.pkg` + `.sha256` (default arm64) and
`Apfelbindung-4.0.1-universal.pkg` + `.sha256` (optional universal) assets, while `v4.0.0`
remains available as the previous published release.

## Installation

### macOS says Apfelbindung is damaged, cannot be opened, or is from an unidentified developer

Apfelbindung 4.0.1 is distributed as an **ad-hoc signed, non-notarized** build, so Gatekeeper
blocks the first launch/install. Follow [Installing an unsigned build](unsigned-install.md):
allow the installer in **System Settings → Privacy & Security → Open Anyway** (or
Control-click → Open), and remove quarantine if needed.

### The checksum check fails

```bash
cd ~/Downloads
shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256
```

If it does not print `Apfelbindung-4.0.1.pkg: OK`, do not install the package. Re-download both
files from the same release (or rebuild with `./build-pkg.sh`) and verify again. The 4.0.1
arm64 release package is **3,472,020 bytes** (3.3 MB) with SHA-256
`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`.

### Does Apfelbindung run on Intel Macs? / What is the macOS 26 Intel-components warning?

The default 4.0.1 build and `Apfelbindung-4.0.1.pkg` are **Apple Silicon (`arm64`) only**. On
macOS 26 a package containing Intel (`x86_64`) code triggers a warning that those components
will soon be deprecated, so the default avoids them. For an Intel Mac you can build the optional
universal artifact manually from source:

```bash
BUILD_ARCHS=universal ./build-pkg.sh
```

This produces `Apfelbindung-4.0.1-universal.pkg` (`arm64` + `x86_64`) and its own `.sha256`
without overwriting the default arm64 package. Verify the universal checksum instead:

```bash
shasum -a 256 -c Apfelbindung-4.0.1-universal.pkg.sha256
```

The 4.0.1 universal release asset is **6,580,249 bytes** (6.3 MB) with SHA-256
`45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`; it was verified by
`lipo -archs` (`x86_64 arm64`), metadata (`4.0.1`, `hostArchitectures="arm64,x86_64"`), 8
localizations × 843 keys, and an isolated Rosetta `x86_64` launch smoke (`arch -x86_64`).
Real Intel-hardware verification is not available and is not claimed as passed.

### Which version is installed?

```bash
plutil -p /Applications/Apfelbindung.app/Contents/Info.plist | grep CFBundleShortVersionString
```

It should print `"4.0.1"`. The same version is shown in **Apfelbindung → Settings → About** and
**Updates**.

### Can I install with Homebrew?

Not yet. `Casks/apfelbindung.rb` is present in the repository for version 4.0.1 with SHA-256
`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641` matching
`Apfelbindung-4.0.1.pkg.sha256`; `ruby -c` (`Syntax OK`), `brew style` (no offenses) and the
offline Homebrew auditor (`AUDIT OK`) pass, but no tap or Homebrew Cask submission has been
published. Official Homebrew Cask submission is blocked until a signed and notarized build
exists. See [Homebrew cask](homebrew-cask.md) for manual tap instructions (the `v4.0.1`
GitHub Release includes the arm64 `.pkg` + `.sha256` referenced by the cask); the current
release `v4.0.1` is at
[github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1)
and the prior release `v4.0.0` is published at
[github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0).

## Discovery, connection, and pairing

### The phone does not appear

- Confirm both devices are on the same Wi-Fi/LAN and KDE Connect is open on the phone.
- Confirm Apfelbindung has **Local Network** access and that the macOS firewall is not
  blocking incoming connections (UDP 1716 and TCP 1716–1764).
- Use **Settings → Devices → Connect by IP** with the phone's Wi-Fi IP, or its
  `100.x.x.x` Tailscale IP when connecting through Tailscale. Enable **Remember this IP and
  connect automatically** to reuse it.
- Toggle Wi-Fi/KDE Connect on the phone or restart KDE Connect to trigger a new UDP announce.

### Pairing keeps waiting or never completes (issue #3)

Pairing attempts use a 30-second timeout and each attempt has a fresh token/timestamp, so an
old timeout cannot cancel a newer attempt. Cancel the pending request from the device row and
try again; if the flow is stuck, unpair any stale entry on both sides (forget the Mac in KDE
Connect on the phone) and pair again. Verify that both sides show the same verification key.

The protocol hardening (timeouts, duplicate/stale/replayed pair rejection, timestamp
persistence across restarts, certificate pinning on re-pair) is covered by logic tests. The
final repeated accept/reject/cancel/unpair/re-pair retest on a real Android phone (issue #3)
is still listed as pending in the project's real-device E2E record as of 4.0.1;
it is not reported as passed until executed with the phone.

### Pairing verification key does not match

Do not accept. Unpair/forget the device on both sides, check that no VPN/proxy is intercepting
traffic, and pair again. Re-pairing requires a new confirmation and replaces the pinned
certificate; old certificates are rejected after unpairing.

### I migrated from KonnectMac and my phone still shows the old Mac

The fork uses a new bundle identifier (`com.apfelbindung.app`), so the old pairing does not
carry over. Unpair the old computer in KDE Connect on the phone, install Apfelbindung, and
pair fresh. See [Migrating from KonnectMac](migration-from-konnectmac.md).

### Why is a feature grayed out and says "Not supported"?

Apfelbindung reads `incomingCapabilities` and `outgoingCapabilities` from the remote device's
KDE Connect identity and disables features the remote client does not implement. The same
localized message is shown in all 8 languages, for example:

- English: “This feature is not supported by the KDE Connect client on the other machine.”
- Español: “Esta función no es compatible con el cliente de KDE Connect de la otra máquina.”
- Deutsch: “Diese Funktion wird vom KDE Connect-Client auf dem anderen Gerät nicht unterstützt.”

This is expected when the remote client lacks a plugin; for example current KDE Connect
Android clients do not include the `shareinputdevices` plugin, so **Input Sharing** is grayed
out with **Not supported** and cannot be toggled on. Its **Kill Switch: Release Input** remains
available as a safety control. Input Sharing works only with a compatible desktop KDE Connect
client that advertises `kdeconnect.shareinputdevices` or
`kdeconnect.shareinputdevices.request`. Outgoing **Send Notifications** additionally requires
the remote to accept incoming `kdeconnect.notification`; plugin toggles, quick actions, cards
and action buttons for unsupported features are disabled until you connect a compatible remote.
Before any identity capabilities arrive, features are treated as supported so nothing is
grayed out prematurely; the last known capability set is kept per paired device across
relaunches. Local management surfaces (for example editing commands) stay available even when
remote execution is marked unsupported.

## Permissions and platform limits

### System Settings shows Accessibility or Input Monitoring ON after replacing an unsigned/ad-hoc build, but the feature is denied

Apfelbindung 4.0.1 is distributed as an **ad-hoc signed** build. Every rebuild or replaced copy
of `/Applications/Apfelbindung.app` has a different code directory hash (CDHash), so macOS TCC
can keep the Accessibility or Input Monitoring switch visibly **ON** for the previous identity
while denying the new binary. This is expected on each development rebuild. Fix it by opening
**System Settings → Privacy & Security → Accessibility** and **Input Monitoring**, switching
Apfelbindung **off and back on**, or removing it with **−** and re-adding
`/Applications/Apfelbindung.app`, then pressing **Re-check** in Apfelbindung. A clean final
install grants once and keeps working until the app is replaced; a Developer ID-signed and
notarized build would preserve the permission identity across upgrades, but signing is out of
scope for 4.0.1. See [Installing an unsigned build](unsigned-install.md#permissions-show-on-but-the-app-still-cannot-use-accessibility-or-input-monitoring).

### Notifications are enabled in System Settings but the app or Settings list looks stale

Apfelbindung refreshes the notification authorization state automatically on launch, when the
app becomes active, and when you open **Settings → Permissions** or the menu bar popover;
**Re-check** forces another read without prompting. macOS can still keep a stale Notifications
icon, settings entry, or cached permission display from a previous install. Refresh it by
re-registering the app with LaunchServices and/or logging out and back in:

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Apfelbindung.app
```

Then quit and reopen Apfelbindung, or log out and back in if System Settings still shows the old
entry. Also confirm the app is the current `/Applications/Apfelbindung.app` (not a copy in
Downloads or a build folder) and check the `[App] Notifications: status=…` line in the log.

### Notifications do not appear or OTP/SMS codes are missing on Android 15+

- Allow Notifications for Apfelbindung in macOS System Settings.
- On Android 15+, grant sensitive notification access to KDE Connect:

  ```bash
  adb shell appops set org.kde.kdeconnect_tp RECEIVE_SENSITIVE_NOTIFICATIONS allow
  ```

  Reboot the phone after running it. Alternatively disable Android's enhanced notifications
  (loses smart replies/suggested actions). See
  [Notifications and clipboard](notifications-and-clipboard.md).

### Remote mousepad, keyboard, presenter, digitizer, or input sharing does not work

Use **Request Access** / **Request Input Monitoring** in onboarding, Permissions, Remote Input,
Input Sharing or the Presenter window: it activates the app, triggers the real macOS request
prompt, refreshes status, and opens the matching **System Settings → Privacy & Security →
Accessibility** or **Input Monitoring** pane if access is still not granted. Nothing prompts
automatically at launch. The app explains missing permissions and will not simulate success.
Check that the specific plugin is enabled for the selected device in **Settings → Plugins**,
reconnect the device, and re-check the Permissions panel. Also check whether the card/plugin
row shows **Not supported** with the localized message: the remote KDE Connect client must
advertise the capability (for example Input Sharing requires a compatible desktop client with
`shareinputdevices`; current KDE Connect Android clients lack it). Core presenter keys do not
need Screen Recording; the phone's presenter pointer is shown as a red dot overlay on the
active screen.

### Contacts are not shared or contact names do not appear

Grant Contacts permission in **Settings → Permissions** and enable the Contacts plugin for
the device. Remote contact requests never trigger the macOS permission prompt: until you grant
access locally, requests receive an empty response. Without permission the app still works
and shows phone numbers. Contact changes refresh on the next request. Contact data is not
logged.

### Clipboard does not receive text from Android

Android 10+ restricts background clipboard access. Open KDE Connect on the phone, select the
Mac, and tap **Send clipboard**. Check the per-device **Send Mac clipboard automatically** and
**Receive phone clipboard** toggles in **Settings → Plugins**. Text over 128 KiB is skipped;
clipboard files/images use `kdeconnect.clipboard.file` where supported and are subject to the
2 GiB transfer limit.

### Media controls or volume show Unavailable / empty

- Media control uses MediaRemote (a private macOS framework). If it cannot be loaded or no
  player is active, the UI shows an empty/unavailable state without crashing.
- The phone's player uses the Android-compatible flow (`requestPlayerList` → auto-select the
  first/active player → separate `requestNowPlaying`; actions are separate `{player, action}`
  packets). Press **Refresh** to request the player list/status again or start playback on
  the phone; if no player is active or the phone does not support `kdeconnect.mpris.request`,
  the card stays in a controlled empty/error state.
- System volume uses CoreAudio's default output device and exchanges `sinkList` entries
  (`name`, non-empty `description`, `volume`, `muted`, `maxVolume: 100`, `enabled: true`) plus
  `requestSinks` / name-matched volume and mute requests. If no output device exists or a
  stream is missing, the panel shows an actionable empty/error state.

### How do I change the app language?

Open **Settings → General → Language** and choose **System** (the default) or one of 8
languages: Español, English, Français, Deutsch, Português, Italiano, 日本語, 简体中文. The switch
applies immediately without restarting, including open windows, the menu bar, alerts and dynamic
errors, and persists across launches. The Preferences category bar wraps its seven categories so
all of them stay visible even with long labels and in Simplified Chinese. **System** follows the first supported language in your
macOS language preferences; an unsupported system language falls back to English. See
[User guide](user-guide.md#localization).

### SFTP says macFUSE/sshfs is missing

SFTP mounting is optional and requires a separate `sshfs`/macFUSE installation. Check with:

```bash
which sshfs
```

Install macFUSE/sshfs using your preferred method, click **Re-check sshfs**, then **Request
browsing** and **Mount**. Incoming session details are stored as pending and never
auto-mounted; the validated session port is passed to `sshfs`. Credentials stay in memory
only and mounts are confined to `~/Library/Application Support/Apfelbindung/SFTP/`.
Apfelbindung does not run an SFTP server, so requests from the phone to browse the Mac are
reported as unsupported.

### Experimental Mac-to-phone notifications do not show other Mac apps

That is expected. macOS has no public global notification observer, so the experimental
**Send Notifications** plugin (disabled by default) can send only notifications generated by
Apfelbindung: the **Send test notification** button and file-received alerts. It never reads
other apps' notifications, the Notification Center database, or Accessibility input, and it
never mirrors incoming phone notifications back to the phone. Enable both the plugin and its
per-device experimental toggle in **Settings → Plugins**.

### Remote commands fail or show no output

Commands must use an absolute path or `~/...` (for example `/usr/bin/osascript`) and are
executed directly without a shell, so shell syntax/globs/pipes are not interpreted. Unknown
commands are rejected. Commands marked for confirmation wait for **Allow & Execute** on the
Mac; dismissing the dialog denies them. Output is capped at 16 KB per stream and commands time
out after 30 seconds. Check exit code and stderr in the **Commands** view.

Make sure **Run Commands** is enabled both in Apfelbindung (**Settings → Plugins → Run
Commands**) and in KDE Connect on Android (**Settings → Plugin settings → Run Commands**), then
reconnect the device so the command list is announced using the Android-compatible
`kdeconnect.runcommand`/`request`/`output` packets. If the remote client does not advertise
Run Commands capability, the page shows the localized **Not supported** message and disables
remote execution/mock simulation while still letting you manage the local list. To test
without a phone, open **Commands → Mock phone request**: use **Safe sample** (creates
`/bin/echo` with `Hola desde Apfelbindung`) or **Confirmation sample** (creates `/bin/echo`
with `Confirmado` requiring confirmation), pick it and click **Simulate request**. The mock
uses the same request packet and handler path as Android, so the confirmation sheet, output
card and logs behave identically; it requires a paired, connected device with Run Commands
enabled.

### MMS attachments

Incoming MMS attachments can be downloaded, canceled, retried, opened, or saved from
**Messages**. Expired/failed attachments show an error with **Retry**. Sending MMS with
attachments from the Mac is not supported in 4.0.1 (SMS sends text).

### My find-this-Mac or remote-input session keeps the display awake

Screensaver Inhibit creates an `IOPMAssertion` only while remote input is active and releases
it when input stops, the device disconnects, or the app quits. Verify with:

```bash
pmset -g assertions
```

## Updates and privacy

### How do update checks work? Does the app phone home?

No automatic checks. **Settings → Updates → Check Now** makes one HTTPS request to the GitHub
Releases API with an ephemeral session, no token, and no persistent cookies. Offline,
rate-limit, timeout, and malformed responses show an error without blocking the app. Downloads
show progress and can be canceled; they are restricted to GitHub release hosts (and expected
redirect hosts), the received size is enforced against the package limit, and a published
`.sha256` checksum is required. Missing, mismatched, or oversized packages are rejected and
removed; **Open Installer** stays disabled unless verification succeeded. Apfelbindung never
installs silently.

### What data is stored locally and what is logged?

See [Privacy](privacy.md) for paths and details. In short: traffic stays on your LAN/Tailscale,
there is no telemetry or crash reporting, local data stays on the Mac, and every log line is
redacted to omit OTP codes, SMS/notification text, contact names/numbers, clipboard content,
and secrets. Logs are at `~/Library/Application Support/Apfelbindung/apfelbindung.log`
(rotated to `.log.1`). Protocol metadata, device names/IDs, and filenames may still appear;
review logs before sharing.

### Where are logs and how do I inspect them?

```bash
tail -n 100 "$HOME/Library/Application Support/Apfelbindung/apfelbindung.log"
```

Share only relevant, redacted excerpts in bug reports; never include `.env` values, tokens, or
personal data.

## Multiple devices

### Toggles or messages seem to affect the wrong device

Check the selected device at the top of the sidebar and in **Device**; all device sections
apply to that active device. Plugin toggles and settings are per device. Use **Settings →
Devices** to select or unpair a paired device. If two devices show mixed state, report the
steps; the app avoids single-device shortcuts such as `pairedDevices.first`, and each device
has independent plugin instances and stored state.

## Uninstall

```bash
./uninstall.sh
```

Quit the app and run the script from the repository. It removes Apfelbindung's app, Application
Support, Caches, and preferences, and also removes legacy KonnectMac traces. If **Launch at
Login** was enabled, also check `~/Library/LaunchAgents/com.apfelbindung.app.plist`; if you
installed via package and want to forget the receipt, run
`sudo pkgutil --forget com.apfelbindung.app`. The Homebrew cask's `zap` stanza lists the same
local data paths; see [Homebrew cask](homebrew-cask.md).

## Known 4.0.1 limitations

- **Signing and notarization** are excluded by the current 4.0.1 scope decision; builds are
  ad-hoc signed/unsigned and show Gatekeeper warnings.
- **Real-device E2E matrix** (including pairing issue #3 retest, every plugin and every
  button/control, the 8-language switch, two-device rows and optional/experimental features) is
  pending completion and is not claimed as passed in documentation. Use the exhaustive
  [E2E test guide](e2e-test-guide.md); every item starts **PENDING USER**.
- **Independent QA/security review:** S16/S17 findings were fixed in S18 with regression tests.
  The post-S18 independent security re-review is recorded as **PASS with no open
  Critical/High**; QA's post-S18 static re-review verified the fixes with no open
  Critical/High/Medium, but QA does not recommend closure until the real-device E2E matrix
  runs. Documented security residuals (saved local paths in logs, unbounded
  discovery-driven outbound attempts, SFTP first-mount TOFU) remain in the security report.
  See [ROADMAP.md](../ROADMAP.md) for the current state rather than assuming review closure.
- **Default arm64; Intel blocked/deprecated:** the default build and `.pkg` are `arm64`-only
  for Apple Silicon because macOS 26 warns that Intel (`x86_64`) components will soon be
  deprecated. `BUILD_ARCHS=universal ./build-pkg.sh` remains a manual opt-in producing
  `Apfelbindung-4.0.1-universal.pkg` (built and verified: **6,580,249 bytes**, 6.3 MB, SHA-256
  `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`,
  `lipo -archs` = `x86_64 arm64`, `Distribution` version `4.0.1` with
  `hostArchitectures="arm64,x86_64"`, 8 localizations × 843 keys, and isolated Rosetta
  `x86_64` launch smoke passed; the arm64 package checksum stayed
  `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`). The previous 4.0.0
  universal artifact was verified by build/`lipo`/metadata (`x86_64 arm64`), not launch-smoked.
  Real Intel hardware was not available for a smoke test; do not treat Intel hardware
  validation as passed.
- **Homebrew cask publication** is manual and blocked until a signed and notarized release
  exists.
- **Outgoing MMS attachments**, **virtual monitor** (not applicable on macOS), and **global
  Mac-to-phone notification capture** remain out of scope.
