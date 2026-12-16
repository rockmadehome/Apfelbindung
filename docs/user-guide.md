# Apfelbindung 4.0.1 user guide

This guide covers installing, pairing, and using Apfelbindung 4.0.1 with KDE Connect on an
Android phone (KDE Connect 1.34 or later) or a compatible KDE Connect device.

## What's new in 4.0.1

Apfelbindung 4.0.1 updates the copyright attribution in the README and **About** tab to lead
with **Eduardo Grendi Molina** while crediting the original
[KonnectMac](https://github.com/aryarajsingh/KonnectMac) project by **Aryaraj Singh**. It also
includes remote capability gating (features unsupported by the connected client are grayed out
with the localized **Not supported** message) and the Android-compatible Run Commands protocol
with the in-app **Mock phone request** harness.

## Requirements

- macOS 14 (Sonoma) or later. The default build and `Apfelbindung-4.0.1.pkg` are **Apple Silicon (`arm64`) only**; Intel Macs need the manual universal build described below. macOS 26 warns that Intel (`x86_64`) components will soon be deprecated, and real Intel hardware verification is not available.
- KDE Connect on your phone:
  [Google Play](https://play.google.com/store/apps/details?id=org.kde.kdeconnect_tp) or
  [F-Droid](https://f-droid.org/packages/org.kde.kdeconnect_tp/).
- Both devices on the same Wi-Fi/LAN, or reachable through Tailscale/direct IP.
- Optional: `sshfs` with macFUSE for SFTP mounting (not required to build or use the app).

## Install

### From the package

Download `Apfelbindung-4.0.1.pkg` (and its `.pkg.sha256`) from the current
[GitHub Release](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1) (title
**Apfelbindung 4.0.1**) — `v4.0.0` is the previous published release — or build the package
locally with `./build-pkg.sh` (see [Build from source](../README.md#build-from-source)). The
release provides four assets: `Apfelbindung-4.0.1.pkg` + `.sha256` (default **`arm64`-only**
for Apple Silicon) and `Apfelbindung-4.0.1-universal.pkg` + `.sha256` (optional universal
`x86_64` + `arm64`). The default `Apfelbindung-4.0.1.pkg` (**3,472,020 bytes**, 3.3 MB,
SHA-256 `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`) is **`arm64`-only**
for Apple Silicon. On an Intel Mac, download `Apfelbindung-4.0.1-universal.pkg` (**6,580,249
bytes**, 6.3 MB, SHA-256 `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`)
or build it manually with `BUILD_ARCHS=universal ./build-pkg.sh` (Rosetta `x86_64`
launch-smoked; note the macOS 26 `x86_64` deprecation warning; real Intel hardware is
unverified). Verify the checksum before installing:

```bash
cd ~/Downloads
shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256
```

A successful check prints `Apfelbindung-4.0.1.pkg: OK` (for the universal artifact use
`Apfelbindung-4.0.1-universal.pkg.sha256`). If verification fails, do not install the package;
download or rebuild it and check the checksum again.

The package is unsigned and the app is ad-hoc signed (not notarized). Follow
[Installing an unsigned build](unsigned-install.md) to pass Gatekeeper and then install:

```bash
sudo installer -pkg Apfelbindung-4.0.1.pkg -target /
```

Or double-click the `.pkg` and use Installer. You can check the installed version with:

```bash
plutil -p /Applications/Apfelbindung.app/Contents/Info.plist | grep CFBundleShortVersionString
```

It should report `"4.0.1"`.

The Homebrew cask is stored in the repository as `Casks/apfelbindung.rb` for version 4.0.1
with SHA-256 `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641` matching
`Apfelbindung-4.0.1.pkg.sha256`; `ruby -c`, `brew style` and the offline Homebrew auditor pass
(`AUDIT OK`), and the `v4.0.1` GitHub Release includes the matching arm64 `.pkg` + `.sha256`.
The cask itself is **not published** to a tap or Homebrew Cask yet. See
[Homebrew cask](homebrew-cask.md) for manual tap/submission instructions (blocked until a
signed and notarized build exists).

If you are coming from KonnectMac, read
[Migrating from KonnectMac](migration-from-konnectmac.md) first.

## First launch and onboarding

1. Launch Apfelbindung from `/Applications`.
2. Follow the onboarding wizard:
   - Install/confirm KDE Connect on the phone.
   - Allow macOS **Notifications** (needed for mirrored phone notifications and call alerts).
   - Review the Android 15+ **OTP & SMS Visibility** instructions if your phone runs Android 15
     or later.
   - Optionally grant **Accessibility** (remote mousepad/keyboard, presenter, digitizer, input
     sharing).
   - Optionally grant **Input Monitoring** (only for Input Sharing).
   - Optionally grant **Contacts** (contact sharing and contact-name resolution).
   - Review **Screen Recording** (optional; core presenter control works without it).
   - Create the local secure identity used for encrypted pairing.
   - Choose **Launch at Login** if desired.
   - If Tailscale was detected, optionally enter the phone's Tailscale IP.
3. Look for the apple-with-waves icon in the menu bar. Clicking it opens the popover; choose
   **Open Apfelbindung** to open the main window.

The app remains usable if optional permissions are denied; the affected features explain what
is missing and how to grant it. Explicit **Request Access** / **Request Input Monitoring**
buttons activate the app, trigger the system prompt for Accessibility/PostEvent or Input
Monitoring, refresh status, and open the matching System Settings pane when access is still not
granted. Nothing prompts automatically at launch. Permissions can be reviewed later in
**Settings → Permissions** or in the main window's **Permissions** panel. See [Privacy](privacy.md#permissions) for what
each permission is used for.

### Android 15+ OTP/SMS visibility

Android 15 hides sensitive notification content from third-party apps. To let KDE Connect see
OTP/SMS notifications, connect the phone with USB debugging enabled and run:

```bash
adb shell appops set org.kde.kdeconnect_tp RECEIVE_SENSITIVE_NOTIFICATIONS allow
```

Reboot the phone afterwards. The onboarding wizard also shows the alternative (disabling
enhanced notifications) and explains the trade-off. More details are in
[Notifications and clipboard](notifications-and-clipboard.md).

## Pairing a device

1. Open KDE Connect on the phone on the same Wi-Fi network.
2. The phone appears in the menu bar popover under **Available** (or in the main window's
   device list). Click **Pair**.
3. Compare the verification key shown on the Mac and on the phone; they must match.
4. Accept on the phone (or accept the phone's request on the Mac). The device becomes paired
   and its certificate is pinned.
5. If UDP discovery is blocked (VLAN, guest Wi-Fi, Tailscale), open **Settings → Devices →
   Connect by IP**, enter the phone's IP address (for example a `100.x.x.x` Tailscale address),
   and click **Connect**. Enable **Remember this IP and connect automatically** to reconnect
   later.

Pairing requests time out after 30 seconds if the other side does not respond; you can cancel
an outgoing request from the device row. After unpairing, the old certificate is rejected; pair
again and verify the key before accepting.

## Main window

The sidebar lists devices, quick actions for the selected device (**Ping**, **Find**, **Send**),
and the sections **Device**, **Notifications**, **Messages**, **Commands**, **Remote Input**,
and **Settings**. Everything in a device-scoped section applies to the selected device shown
at the top of the sidebar. With multiple devices, select a device in the sidebar or via the
**Devices** picker; plugin toggles, notifications, SMS threads, and settings are kept per
device.

## Settings

**Settings** has a custom wrapping top category bar (General, Devices, Plugins, Permissions,
Updates, Privacy, About) so all categories remain visible in all 8 languages and window sizes:


- **General** — device name, device ID (read-only), **Launch Apfelbindung at login**, the
  **Language** picker (**System** default + 8 languages, applied immediately without restart),
  and the folder where received files are saved.
- **Devices** — **Connect by IP** and the list of paired devices (select or unpair).
- **Plugins** — per-device toggles for every plugin, notification app filters, clipboard
  direction controls, SFTP controls, and the experimental Send Notifications panel.
- **Permissions** — status of Notifications, Accessibility, Input Monitoring, Contacts, and
  Screen Recording, with request/open-settings/re-check buttons.
- **Updates** — on-demand GitHub Releases update checker with download, cancel, checksum
  verification, and Installer handoff.
- **Privacy** — the in-app privacy summary.
- **About** — version, copyright attribution (Eduardo Grendi Molina and original KonnectMac by Aryaraj Singh), and links.

Plugins that are disabled for a device ignore that device's packets and show as disabled in
the UI; enabling or disabling a plugin for one device does not change another device.

### Compatibility with the remote KDE Connect client

Apfelbindung reads the `incomingCapabilities` and `outgoingCapabilities` arrays from the
remote device's `kdeconnect.identity` packets (and retains the last known set per paired device
across relaunches). If the remote client does not advertise the capability a feature needs,
that feature is shown grayed out with a **Not supported** badge and a localized explanation
instead of actionable controls: plugin toggles in **Settings → Plugins** and the device
overview grid are disabled, quick actions and cards are disabled or replaced by an
unsupported card, and the relevant action buttons in Messages, Commands, Remote Input and the
Presenter window are disabled. Local data management (for example editing the command list)
remains available. Before identity capabilities are received, features are treated as
supported to avoid false warnings, and the UI updates live when capabilities arrive or change.

The message is shown in the currently selected language, for example:

- English: “This feature is not supported by the KDE Connect client on the other machine.”
- Español: “Esta función no es compatible con el cliente de KDE Connect de la otra máquina.”
- Deutsch: “Diese Funktion wird vom KDE Connect-Client auf dem anderen Gerät nicht unterstützt.”

The same localized message is available in all 8 languages (français, português, italiano,
日本語, 简体中文). In particular, **Input Sharing** requires a remote client that supports
`kdeconnect.shareinputdevices`; current KDE Connect Android clients do not ship that plugin,
so the Input Sharing toggle is disabled with this message on an Android phone. Input Sharing
works only with a compatible desktop KDE Connect client that advertises the capability.

## Features

### Notifications and calls

- Mirrored phone notifications appear in macOS Notification Center and in the selected
  device's **Notifications** view, including notification images when the phone sends them.
- In **Settings → Plugins → Notification apps…** you can limit which phone apps appear on this
  Mac; disabling an app hides its existing notifications on the Mac without deleting them on the
  phone.
- If a notification includes actions, use **Phone actions** in the notification view; inline
  reply is supported for Android notifications that advertise a reply action.
- Incoming calls and call alerts are shown with optional media pause/resume via MediaRemote.
- OTP codes are detected and shown for copying, subject to the Android 15 setting above.
- **Experimental Mac-to-phone notifications** are off by default in both the plugin and the
  per-device panel. When enabled, only notifications generated by Apfelbindung — the **Send
  test notification** button and file-received alerts — are sent to the paired phone.
  Apfelbindung does not read other Mac apps' notifications, the Notification Center database,
  or Accessibility input, and never mirrors incoming phone notifications back to the phone.
  Incoming remote notification IDs feed the loop guard so echo is prevented.

### Messages, SMS and MMS

- **Messages** shows conversations per device, with thread history and sending from the Mac.
- Mark a conversation read with **Mark Read**; unread indicators update and persist in the local
  cache.
- A failed send shows **Failed** with **Retry** or **Discard** instead of pretending success.
  If the phone does not confirm delivery, the view does not mark the message as sent.
- Incoming MMS attachments show an attachment indicator. Use **Download** to fetch them with
  progress and **Cancel** support, then **Open** or **Save…**. Failed or expired attachments
  show an error and **Retry**; the conversation history stays intact while downloading.
- Sending MMS attachments from the Mac is outside the current scope (SMS sends text); see
  [FAQ](faq.md).
- **SMS Messages** is disabled by default for each device (preserving the pre-4.0 behavior);
  enable it per device in **Settings → Plugins**.

### Clipboard

- Text clipboard sync works in both directions with independent per-device toggles **Send Mac
  clipboard automatically** and **Receive phone clipboard**. **Send clipboard now** sends the
  current Mac text once even when automatic sending is off.
- Files and images copied on either side use `kdeconnect.clipboard.file` where supported, with
  the same direction controls. Received clipboard files are stored under
  `~/Library/Application Support/Apfelbindung/Clipboard/`, and inline images can be pasted
  directly.
- Text larger than 128 KiB is not sent; files larger than 2 GiB are rejected with an error. A
  failed transfer never leaves the pasteboard half-written.
- On Android 10 and later, Android normally blocks background clipboard reads. If copying on the
  phone does not send text, open KDE Connect on the phone, select the Mac, and use **Send
  clipboard**.

### File transfer

- Drag files onto the menu bar icon, use the **Send** quick action, or use the macOS Services
  item **Send to Phone via Apfelbindung**.
- Transfers use encrypted TLS payload channels, show progress in the device's **Messages →
  Transfers** list, and support **Cancel** (partial files are cleaned up) and **Retry**.
- Completed receipts indicate whether the SHA-256 checksum was verified. The framework limit is
  2 GiB per file; files exceeding it fail with a clear error.
- Received files go to the folder configured in **Settings → General**.

### Remote commands

- Open the **Commands** section to manage a persistent list of commands (name, executable,
  arguments, and **Requires explicit confirmation on the Mac before running**).
- Make sure the **Run Commands** plugin is enabled for the device in **Settings → Plugins**
  and in KDE Connect on Android (**Settings → Plugin settings → Run Commands**), then
  reconnect the phone if needed.
- Commands are announced using the upstream KDE Connect Android/desktop Run Commands protocol:
  `kdeconnect.runcommand` carries `commandList` as a JSON string mapping each command key to
  `{"name": …, "command": …}` plus `canAddCommand: false`; incoming
  `kdeconnect.runcommand.request` packets handle `requestCommandList`, `stop`, `setup`
  (ignored) and `key` (legacy `command` also accepted). Execution reports
  `kdeconnect.runcommand.output` packets with an incrementing integer id:
  `commandStarted`, chunked `commandOutput` (`stdout`/`stderr` arrays, at most 5 lines per
  packet), and `commandFinished` with `success` and `exitCode`.
- When the phone asks to run a command, Apfelbindung launches the executable directly with its
  arguments—no shell interpolation. Relative paths and unknown commands are rejected.
- Commands marked for confirmation show an **Allow & Execute** / **Deny** dialog on the Mac;
  dismissing the dialog denies the request and returns a failed/cancelled result to the phone.
  Output, stderr, exit code, timeout (30 seconds), and truncation (16 KB per stream) are shown
  in the Commands view and returned to the phone.
- The executable path must be absolute or start with `~/` (for example `/usr/bin/osascript`).
- **Mock phone request** (test without Android): the Commands view includes a **Mock phone
  request** card. Click **Safe sample** to create (or select, if already present) a
  `/bin/echo` command with argument `Hola desde Apfelbindung` (no confirmation), or
  **Confirmation sample** to create `/bin/echo` with `Confirmado` and confirmation required.
  Choose a command in the picker and click **Simulate request**. The simulation builds the
  same `kdeconnect.runcommand.request` packet with `key` and calls the same plugin handler as
  an incoming phone request, so the confirmation sheet, output card, logs and result handling
  are identical to the Android path. It requires a paired, connected device with the Run
  Commands plugin enabled; otherwise the card explains the missing requirement. If the remote
  client does not support Run Commands, the card is disabled with the localized unsupported
  message.

### Remote input, presenter and screen sharing

- **Remote Input** has panels for **Mousepad & remote keyboard**, **Presenter**, **Digitizer
  (pen / tablet)**, **Input Sharing**, and a system-state summary.
- **Mousepad & remote keyboard** post cursor moves, clicks, scroll, text, and special keys
  (`enter`, `backspace`, arrows, etc.) to the focused Mac app. Accessibility permission is
  required; without it the UI explains the missing permission and nothing is simulated.
- **Presenter** uses KDE Connect's upstream presenter flow: phone gyroscope `dx`/`dy` packets
  (`kdeconnect.presenter`) move a transparent, click-through, always-on-top red-dot/laser
  overlay on the active Mac screen without moving the Mac cursor (and without needing
  Accessibility); `stop:true` or a 500 ms inactivity timeout hides it. Slide previous/next,
  fullscreen (F5), escape and Ctrl +/- zoom are sent by the phone through
  `kdeconnect.mousepad.request` and reach the focused app when Accessibility is granted; the
  Presenter window/section marks the session active and shows the current action immediately.
  Use **Open Presenter Window** for local controls and **Exit Presenter Mode**; closing it,
  disconnecting or quitting releases input and cleans up the pointer overlay. Core presenter
  keys don't require Screen Recording.
- **Screensaver Inhibit** creates an `IOPMAssertion` while remote input is active and releases
  it when activity stops, the plugin/device disconnects, or the app quits. You can inspect
  assertions with `pmset -g assertions`.
- **Digitizer** accepts absolute pointer coordinates, pressure, and click for pen/tablet
  sessions, requires Accessibility, rejects malformed/out-of-range packets, and releases the
  session at session end or device disconnect.
- **Input Sharing** shares this Mac's keyboard and mouse with a paired device using a
  listen-only event tap. It requires both **Accessibility** and **Input Monitoring**, and a
  remote KDE Connect client that supports `kdeconnect.shareinputdevices` (compatible desktop
  clients). Current KDE Connect Android clients do not include that plugin, so the toggle is
  disabled and grayed out with the localized **Not supported** message instead of trying to
  start capture. On compatible remotes, there is a **Kill Switch: Release Input** button, and
  disabling the toggle, disconnecting, receiving a stop request, or quitting releases capture
  immediately. Control returns to the Mac; the kill switch remains available even when the
  remote is unsupported.

### Find, lock, battery and connectivity

- **Find phone** (or the **Find** quick action) rings your phone via
  `kdeconnect.findmyphone.request`.
- **Find this Mac**: when a paired phone sends `kdeconnect.findmyphone.request`, Apfelbindung
  plays a loud alert, shows a full-screen visual alert, and temporarily raises/unmutes the
  output volume when possible. The volume is restored when the alert stops or is canceled. A
  second request toggles the alert off. Without an audio output, the visual alert still shows
  and the error is logged without blocking the app.
- **Lock device**: a paired phone can request a Mac lock; the **Lock phone** quick action sends
  `kdeconnect.lock.request`. If the system lock mechanism is unavailable or denied, the UI
  shows a clear error rather than fake success. Unpaired devices are ignored.
- **Connectivity report** shows the phone's network type and signal strength in the device
  header when the phone sends `kdeconnect.connectivity_report`; missing fields show as unknown
  or hidden.
- **Battery** appears in the device list/card and menu bar, with low-battery notifications.

### Media and volume

- **Media Control (Mac)**: the selected device's overview shows Mac now-playing information
  and play/pause/next/previous/stop controls. The phone lists and controls the active Mac
  player via `kdeconnect.mpris` / `kdeconnect.mpris.request` using Android-compatible
  `playerList`, `pos`, `volume`, rate and capability metadata; MediaRemote is a private
  framework, so the UI shows a controlled **Unavailable** state if it cannot be loaded
  instead of crashing.
- **Media Remote (phone)**: the overview requests the phone's player list, automatically
  selects the first/active player, and requests its now-playing metadata in a separate
  packet; play/pause/next/previous/stop are sent as separate `{player, action}` packets (never
  combined with `requestNowPlaying`, which Android handles first and returns). **Refresh**
  requests the list and current status; controls respect the reported player capabilities;
  unsupported/absent players show an empty state and clear on disconnect.
- **Volume**: **Mac speakers** controls the default CoreAudio output volume/mute and responds
  to `kdeconnect.systemvolume.request` from the phone; Mac sinks are sent as Android-compatible
  `sinkList` entries (`name`, non-empty `description`, `volume`, `muted`, `maxVolume: 100`,
  `enabled: true`) and `requestSinks: true` requests are answered. **Phone streams** lets you
  view and change the phone's audio streams/mute and reflects updates from the phone. Missing
  output devices or streams show controlled empty/error states.

### Contacts

- Enable the Contacts plugin and grant macOS Contacts permission from onboarding or the
  Permissions panel to answer paired devices'
  `kdeconnect.contacts.request_all_uids_timestamps` and `.request_vcards_by_uid` requests with
  real vCards from `Contacts.framework`. Contact changes refresh on the next request.
- Remote contact requests never trigger the macOS permission prompt: while access is not
  determined, requests receive an empty response until you grant access locally.
- With permission, SMS threads and notifications display contact names; unknown numbers remain
  numbers. Without permission, the app keeps working with numbers and explains how to grant
  access. Unpaired devices never receive contacts, and contact data is never logged.

### SFTP (optional)

- SFTP is available only when `sshfs`/macFUSE is installed separately; Apfelbindung does not
  bundle an SSH library and does not run an SFTP server on the Mac.
- In **Settings → Plugins → SFTP browsing** you can request browsing from a paired device,
  then **Mount**, **Unmount**, or **Open in Finder**. Incoming session details are stored as
  pending and are never auto-mounted: mounting always requires your explicit **Mount** action.
  The confirmed session port is passed to `sshfs`. Connection credentials are kept in memory
  only and are cleared on unmount, disconnect, unpair, stop, and quit.
- Mounts are confined to `~/Library/Application Support/Apfelbindung/SFTP/`; invalid session
  details, unpaired devices, and disabled plugins are rejected. If `sshfs` is missing, the UI
  explains what to install; check availability with:

  ```bash
  which sshfs
  ```

- Phone-initiated requests to browse the Mac are reported as unsupported because Apfelbindung
  has no SFTP server component.

### Updates

- Open **Settings → Updates** and click **Check Now**. Checks are on demand only; Apfelbindung
  does not contact GitHub at launch.
- If a newer release is available, the panel shows release notes and download options.
  **Download Update** shows progress and supports **Cancel**. A release must publish a
  `.sha256` checksum: downloads are restricted to GitHub release hosts (and expected redirect
  hosts), the actual received size is enforced against the package limit, and a missing,
  mismatched or oversized package is rejected/removed with an error.
- **Open Installer** is enabled only after the `.sha256` verification succeeded and hands the
  verified `.pkg` to macOS Installer; Apfelbindung never installs silently. **Reveal in Finder**
  shows the downloaded package.
- Offline, timeout, rate-limit, and invalid responses show clear errors without blocking the
  app. Current version is shown in **About** and **Settings → Updates**; the 4.0.1 package
  reports version `4.0.1`.

### Localization

The interface is available in **8 languages**: Español, English, Français, Deutsch, Português,
Italiano, 日本語 and 简体中文 (`zh-Hans`). By default **System** follows the first supported
language in your macOS language preferences; an unsupported system language falls back
deterministically to English.

To change the app language, open **Settings → General → Language**, choose **System** or any of
the 8 languages, and the entire open interface switches **immediately without restarting** —
main window, Settings (including the wrapping category bar, which keeps all seven categories
visible in every language), onboarding, notification views, presenter window, menu bar and
menus, alerts, plugin names/descriptions and dynamic error text. The choice persists across
launches.
Missing translations fall back to English; choosing **System** resumes following the macOS
language.

## Troubleshooting and uninstall

See [FAQ and troubleshooting](faq.md) for common issues (Gatekeeper, discovery, pairing
timeouts, Android 15 OTP, clipboard restrictions, permissions, SFTP, updates, and logs).

To uninstall, run the uninstall script from a checkout of the repository:

```bash
./uninstall.sh
```

It quits Apfelbindung, removes `/Applications/Apfelbindung.app`, removes Apfelbindung's
Application Support/Caches/preferences, and also removes legacy KonnectMac app/data if present.
If you enabled **Launch at Login**, also check `~/Library/LaunchAgents/com.apfelbindung.app.plist`;
if you installed via a package and want to clear the receipt, remove it with
`sudo pkgutil --forget com.apfelbindung.app`. See
[Migrating from KonnectMac](migration-from-konnectmac.md) for migration-specific cleanup.
