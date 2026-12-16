# Apfelbindung — KDE Connect parity & release roadmap

Last reviewed: **2026-12-15** (Apfelbindung **4.0.1** release), against `kdeconnect-kde`
(`master`), `kdeconnect-android` (`master`), and the current state of this fork.

This document answers two questions:

1. **What is missing** to reach feature parity with the KDE Connect desktop client?
2. **What is missing** to make Apfelbindung properly distributable?

Status legend: ✅ done · 🚧 partial · ⏳ pending · ⛔ excluded/blocked · ❌ not applicable on macOS

---

## 1. Feature parity

**Score: 24 of 25 areas implemented in code; 1 not applicable on macOS. Real-device E2E
verification remains pending and is not claimed as passed.** The exhaustive per-plugin and
per-control real-device checklist (25 plugin rows, 226 button/control IDs, core flows, alert/error
states and 8-language checks) is in [docs/e2e-test-guide.md](docs/e2e-test-guide.md).
All 24 applicable areas from the original gap analysis are implemented in 4.0.0 code,
including the previously partial Clipboard and SMS/MMS areas. **Send notifications** is
implemented as an explicitly experimental plugin (off by default, limited to the test
notification and file-received alerts), not as general Mac-to-phone notification capture.

| # | Area | KDE Connect plugin / packet types | Status | Notes |
|---|------|-----------------------------------|--------|-------|
| 1 | Ping | `ping` · `kdeconnect.ping` | ✅ | Bidirectional ping. |
| 2 | Battery | `battery` · `kdeconnect.battery`, `.battery.request` | ✅ | Battery level and low-battery alerts per device. |
| 3 | Clipboard | `clipboard` · `kdeconnect.clipboard`, `.clipboard.connect`, `.clipboard.file` | ✅ | Text sync with per-device direction controls; clipboard files/images via `kdeconnect.clipboard.file`; size limits and error handling. |
| 4 | Notifications | `notifications` · `kdeconnect.notification`, `.notification.request`, `.notification.reply`, `.notification.action` | ✅ | Mirroring, history, inline reply, per-app receive filters, phone actions from notification views. Experimental outgoing direction is separate (#22). |
| 5 | Telephony | `telephony` · `kdeconnect.telephony`, `.request_mute` | ✅ | Call alerts with pause/resume via guarded MediaRemote. |
| 6 | SMS | `sms` · `kdeconnect.sms.request_conversations`, `.request_conversation`, `.request`, `.messages`, `.attachment_file`, `.request_attachment` | ✅ | Conversations, sending, delivery failure/retry/discard, mark read, incoming MMS attachment download with progress/cancel/retry and open/save. Outbound MMS attachments remain out of scope. Off by default per device. |
| 7 | File transfer | `share` · `kdeconnect.share.request`, `.share.request.update` | ✅ | TLS payload transfers with progress, cancel, retry, cleanup, checksum verification; drag/drop, quick action, Services. |
| 8 | Find my phone | `findmyphone` · `kdeconnect.findmyphone.request` | ✅ | Ring phone from the Mac. |
| 9 | Find this device | `findthisdevice` · listens to `kdeconnect.findmyphone.request` | ✅ | Loud sound, full-screen visual alert, temporary volume raise/restore; second request stops; unpaired ignored. |
| 10 | Lock device | `lockdevice` · `kdeconnect.lock`, `.lock.request` | ✅ | Lock Mac on request (guarded system lock mechanism with fallback) and request phone lock; clear errors, no fake success. |
| 11 | Connectivity report | `connectivity-report` · `kdeconnect.connectivity_report` | ✅ | Parses signal strength/network type per device; unknown when absent. |
| 12 | Contacts | `contacts` · `kdeconnect.contacts.request_all_uids_timestamps`, `.response_uids_timestamps`, `.request_vcards_by_uid`, `.response_vcards` | ✅ | Real `Contacts.framework` vCards with permission, refresh on change, contact-name enrichment in SMS/notifications; remote requests never prompt (notDetermined returns empty); permission requested only from onboarding/Permissions; denied path keeps numbers; unpaired never receives contacts. |
| 13 | Remote input | `mousepad`, `remotekeyboard`, `remotecontrol` · `kdeconnect.mousepad.request`, `.keyboardstate`, `.echo` | ✅ | CGEvent mousepad and keyboard posting with Accessibility gating; per-device toggle. |
| 14 | Presenter | `presenter` · `kdeconnect.presenter`, `.mousepad.request` | ✅ | `kdeconnect.presenter` `dx`/`dy` moves a click-through always-on-top red-dot overlay (normalized 0…1, aspect-ratio scaled, no cursor movement or Accessibility); slide/fullscreen/escape/zoom keys arrive via `kdeconnect.mousepad.request` (specialKey 8/9/25/14, Ctrl +/-) through RemoteKeyboardPlugin and update session/action state; presenter status window with local exit/cleanup. |
| 15 | Media control | `mpriscontrol` · `kdeconnect.mpris`, `.request` | ✅ | Phone controls Mac player via guarded MediaRemote; response metadata uses Android-compatible `playerList`, `pos`, `volume`, `rate` and capability flags; actions (`PlayPause`, `Play`, etc.) work; now-playing UI and controlled unavailable state. |
| 16 | Media remote | `mprisremote` · `kdeconnect.mpris.request` | ✅ | Android-compatible flow: separate `requestPlayerList` → auto-select first/active player → separate `requestNowPlaying`; actions are their own `{player, action}` packets with no `requestNowPlaying`; parses `pos`/`position`, `playerList`/`players`, capabilities, `volume`, `rate`, `nowPlaying`; selected-player/capability-aware UI, Refresh and controlled empty/error state. |
| 17 | System volume | `systemvolume` · `kdeconnect.systemvolume`, `.request` | ✅ | CoreAudio default output volume/mute; encodes `sinkList` entries with non-empty `description`, `maxVolume: 100` and `enabled: true`; accepts `sinkList`/`sinks`/`streams`; `requestSinks` (legacy `request` parsed) and phone volume/mute commands matched by sink name; synchronized UI and controlled empty/error states. |
| 18 | Remote system volume | `remotesystemvolume` · same packets, reverse | ✅ | Reactive per-device facade/stream controls in the device overview; same `sinkList`/alias parsing and request handling. |
| 19 | Run commands | `runcommand` / `remotecommands` · `kdeconnect.runcommand`, `.request`, `.output` | ✅ | Android/desktop-compatible packets: `commandList` JSON string (`key -> {name, command}`) + `canAddCommand: false`; requests `requestCommandList`/`stop`/`setup` (ignored)/`key` (legacy `command` accepted); `commandStarted`/chunked 5-line `commandOutput`/`commandFinished` with incrementing integer id, `success` and `exitCode`. Persistent JSON list, `Process` with explicit absolute/`~/` executable and arguments (no shell), confirmation dialog on the Mac, output/exit/stderr display, unknown rejection, timeouts and truncation. In-app **Mock phone request** harness creates safe/confirmation echo samples and simulates `key` requests through the identical handler path as Android. |
| 20 | SFTP | `sftp` · `kdeconnect.sftp.request` | ✅ | Optional `sshfs`/macFUSE integration; paired-only browsing request then explicit local mount/unmount; incoming session details stored pending (never auto-mounted); validated session port passed to `sshfs`; confined to Application Support; memory-only credentials; no in-app SFTP server (phone-initiated server requests reported unsupported). |
| 21 | Digitizer | `digitizer` · `kdeconnect.digitizer`, `.session` | ✅ | Absolute coordinates, pressure, click/tool states, Accessibility gated, malformed/out-of-range rejection, session cleanup. |
| 22 | Send notifications | `sendnotifications` · `kdeconnect.notification` (outgoing) | ✅ experimental | Disabled by default at plugin and per-device levels; supported local sources are the test notification and file-received alerts; no other-app scraping or phone-notification mirroring; incoming remote notification IDs are recorded by the live loop guard so echo is blocked. |
| 23 | Screensaver inhibit | `screensaver-inhibit` · reactive, no packet type | ✅ | Ref-counted `IOPMAssertion` while remote input is active; released on stop/disconnect/quit; failure logged without blocking input. |
| 24 | Input sharing | `shareinputdevices` / `shareinputdevicesremote` · `kdeconnect.shareinputdevices`, `.request` | ✅ | Listen-only event tap with Accessibility + Input Monitoring gating, explicit kill switch, immediate release on disable/disconnect/stop/quit. Requires remote capability `kdeconnect.shareinputdevices`/`.request`; current KDE Connect Android clients lack that plugin, so the UI grays out/disables the toggle with the localized **Not supported** message (a compatible desktop KDE Connect client is required). |
| 25 | Virtual monitor | `virtualmonitor` · `kdeconnect.virtualmonitor.request` | ❌ | No macOS equivalent of a virtual Wayland output; not applicable. |

### Extras inside existing plugins — completed

- ✅ **Clipboard files/images** (`kdeconnect.clipboard.file`): copy/paste files and images across
  devices with direction controls, transfer progress/cancel/retry, and error handling.
- ✅ **SMS read state / delivery**: mark threads read (persisted in cache), surface send failures
  with retry/discard; unconfirmed sends are never shown as delivered.
- ✅ **Transfer robustness**: progress, cancellation with partial cleanup, retry/resume-safe
  handling, checksum verification, and large-file (up to 2 GiB framework limit) support for
  share/SMS/clipboard transfers.
- ✅ **Per-device plugin state**: per-device plugin instances and toggles; state does not leak
  between devices and persists across reconnect/restart. Multi-device UI has no
  `pairedDevices.first` dependency.

---

## 2. Protocol, transport and security gaps

| Item | Status | Notes |
|------|--------|-------|
| Protocol v8 identity | ✅ | `protocolVersion: 8`, `timestamp` on `kdeconnect.pair`. |
| v8 pairing verification key | ✅ | SHA-256 over sorted SPKIs + timestamp. |
| Fresh TLS identity per connection | ✅ | Fixes `-9810` handshakes after sleep/wake. |
| TLS `close_notify` on disconnect | ✅ | Peer notices the drop immediately. |
| Reconnect with backoff + connect timeout | ✅ | `O_NONBLOCK` + `poll`, backoff reset on wake/network recovery. |
| UDP discovery port | ✅ | Listens/announces on 1716, no periodic churn while paired. |
| **v8 pre-TLS connection packet** | ✅ | `targetDeviceId` + `targetProtocolVersion` written before the TLS handshake when acting as client and validated from peers; invalid/wrong-target packets rejected cleanly; covered by `ConnectionPacket` logic tests (US-24). A real Linux desktop peer has not been confirmed in this environment, so Linux real-world pairing is **unverified**, not reported as passed. |
| Multi-device | ✅ | Per-device stores/queries, device switcher/sidebar selection, per-device plugin instances and toggles, no `pairedDevices.first`; logic tests cover isolation/persistence (US-05/US-06). Two-phone real-device E2E remains in the pending E2E matrix. |
| Capability accuracy | ✅ | `incomingCapabilities`/`outgoingCapabilities` derived from `PluginRegistry` manifests plus `kdeconnect.pair`; validation tests fail on declared-without-handler or handler-without-declaration and duplicate/invalid directions (US-25). |
| Remote capability negotiation | ✅ | Remote identity `incomingCapabilities`/`outgoingCapabilities` are parsed tolerantly into `Device` (`remoteIncomingCapabilities`/`remoteOutgoingCapabilities`/`capabilitiesKnown`), applied from every identity path (UDP only for unpaired; paired certificates authorize persistence), persisted per paired device across relaunch, and refreshed live on reconnect/identity change. Pure `PluginCompatibility` gates features: unknown capabilities stay supported; bidirectional needs a matching direction, unidirectional requires that direction; `screensaver-inhibit` local-only; `remotesystemvolume` delegates to `systemvolume`; `sendnotifications` requires remote incoming `kdeconnect.notification`; `inputsharing` explicitly requires remote `kdeconnect.shareinputdevices`/`.request` (never inferred from `mousepad.request` overlap). UI grays out/disables unsupported plugin rows/toggles, overview cards/quick actions, Messages, Commands, Remote Input, Presenter window and menu-bar/sidebar actions with **Not supported** plus the localized message in all 8 languages (exact es: “Esta función no es compatible con el cliente de KDE Connect de la otra máquina.”; de: “Diese Funktion wird vom KDE Connect-Client auf dem anderen Gerät nicht unterstützt.”); InputSharingPlugin refuses to start capture on unsupported remotes. Covered by logic T50, `PluginCapabilityTests` and `LocalizationTests`. |
| Pairing edge cases (issue #3) | 🚧 | Implementation and logic tests complete: 30s outgoing timeout, attempt tokens, stale timeout/retry no-ops, cancel, duplicate dialogs, timestamp freshness window, persisted consumed timestamps, UI leaves pairing state. **Real Android phone repeated accept/reject/cancel/unpair/re-pair retest is still pending** in the real-device E2E run and is not claimed as passed. |
| Security hardening | ✅ | Certificate pinning is enforced at the TLS connection boundary before identity/onTLSReady/read-loop dispatch; outgoing paired connections verify the pinned cert immediately after handshake; non-identity packets are held/rejected until peer auth resolves; pre-TLS and UDP identities are provisional only (no session displacement or metadata persistence); `handlePacket` and `Device.handlePacket` require a current TLS, certificate-pinned paired connection; stopped plugins are cleared; pairing confirmations are bound to the exact certificate shown/sent and pinned atomically before `pair=true`; unpair rejects the old cert and re-pair needs a new confirmation/pin (F-01/F-02 fixes). Updater requires a published checksum, restricts hosts/redirects, and enforces actual byte size; SFTP never auto-mounts, uses the session port, no shell, credentials memory-only; logs exclude verification keys, raw shared URLs and packet previews with 0700/0600 log permissions; Contacts never prompts remotely. Regression tests cover the gating/pairing state machines (US-27). |
| Independent security review | ✅ report + re-review / ⏳ live checks | S17 review completed and recorded (`.companion/local/reports/security-4.0.md`): 1 critical, 1 high, 2 medium, 2 low findings; all were fixed in S18 with regression tests. The **post-S18 independent re-review is recorded as PASS — no open Critical/High finding** (static/policy tests). Documented residuals R-01 (saved local path/filenames in logs, Low), R-02 (unbounded discovery-driven outbound attempts, Low/Medium availability) and R-03 (SFTP first-mount TOFU, Low) remain open; live LAN/TLS/TCC/SFTP/updater checks are not executed by the reviewer. |
| Independent QA review | ✅ report + re-check / ⏳ closure | S16 review completed and recorded (`.companion/local/reports/qa-4.0.md`): critical/high connection/pairing findings plus QA F-01..F-09. S18 fixes and regression tests landed; QA's **post-S18 static re-review verified F-01…F-08 fixed and F-09 substantially fixed** (only Low residual was `.gitignore` not covering `*.pkg.sha256`, now fixed in S22). QA still does **not** recommend closure until the real-device E2E matrix runs; QA could not execute commands in its harness (Coordinator-verified results cited). |

---

## 3. Release readiness

| Item | Status | Notes |
|------|--------|-------|
| **Version 4.0.1** | ✅ | `MARKETING_VERSION = 4.0.1` in all Debug and Release project configurations; bundle id `com.apfelbindung.app`; ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`) preserved; app `Info.plist`/About report 4.0.1; `Installer/distribution.xml` updated to 4.0.1; the built `Apfelbindung-4.0.1.pkg` and `Apfelbindung-4.0.1-universal.pkg` report version `4.0.1`, build `1`, and `PackageInfo`/`Distribution` version `4.0.1`. |
| **Local 4.0.1 package** | ✅ | `./build-pkg.sh` builds **arm64-only** Release and wrote `Apfelbindung-4.0.1.pkg` (**3,472,020 bytes**, 3.3 MB) + `Apfelbindung-4.0.1.pkg.sha256` with SHA-256 `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`; `shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256` → `Apfelbindung-4.0.1.pkg: OK`. Verified: package metadata version `4.0.1`, `hostArchitectures="arm64"`, binary `lipo -archs` = `arm64`, `Info.plist` `CFBundleShortVersionString=4.0.1` / `CFBundleVersion=1`, 8 `CFBundleLocalizations` and 8 `.lproj` folders each with packaged `Localizable.strings` (843 keys) + `InfoPlist.strings`, ad-hoc codesign verify valid, package unsigned (`pkgutil --check-signature`: no signature), and isolated arm64 launch smoke passed (temporary `HOME`/`CFFIXED_USER_HOME`, alive >4 s, zero stdout/stderr, isolated log, clean termination, no leftover process). The previous published 4.0.0 arm64 package was `Apfelbindung-4.0.0.pkg` (**3,470,908 bytes**, 3.3 MB) with SHA-256 `cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1` (`Apfelbindung-4.0.0.pkg: OK`), metadata version `4.0.0`, and passed its own isolated arm64 launch smoke. Artifacts stay untracked in git; `v4.0.1` is the current GitHub release at https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1 with the arm64 and universal packages and checksums. |
| **Universal binary (optional manual)** | ✅ | Default build/package is **`arm64`-only** (user decision 2026-12-15) to avoid the macOS 26 warning that Intel (`x86_64`) components are being deprecated. `BUILD_ARCHS=universal ./build-pkg.sh` remains a manual opt-in and wrote `Apfelbindung-4.0.1-universal.pkg` (**6,580,249 bytes**, 6.3 MB, SHA-256 `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`, checksum `OK`) + `.sha256` without overwriting the default arm64 artifact (arm64 checksum stayed `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`). Verified `lipo -archs` = `x86_64 arm64`, `Info.plist` `4.0.1`/`1`, `Distribution` version `4.0.1` with `hostArchitectures="arm64,x86_64"`, 8 `.lproj` folders with 843 keys each, and an isolated Rosetta `x86_64` launch smoke (`arch -x86_64`: alive >4 s, zero stdout/stderr, isolated log, clean termination, no leftover process). The previous 4.0.0 universal artifact was verified by `lipo -archs` (`x86_64 arm64`), `hostArchitectures="arm64,x86_64"` and metadata version `4.0.0`, not launch-smoked. **Intel real hardware smoke is blocked/unexecuted** (no Intel Mac available), and macOS 26 deprecates `x86_64` components. |
| **Code signing** | ⛔ | Excluded by user decision (2026-12-14). App remains ad-hoc signed; no Developer ID/notarization scripts or credentials were added. |
| **Notarization** | ⛔ | Excluded by user decision (2026-12-14); unsigned install flow is documented in [docs/unsigned-install.md](docs/unsigned-install.md). |
| **Homebrew cask** | 🚧 | `Casks/apfelbindung.rb` is at version `4.0.1` with GitHub release URL, Sonoma minimum, pkg installer stanza with `pkgutil: "com.apfelbindung.app"` uninstall, zap paths, and unsigned caveats. SHA-256 updated to `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`, matching `Apfelbindung-4.0.1.pkg.sha256` (the previous 4.0.0 hash was `cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1`, matching `Apfelbindung-4.0.0.pkg.sha256`). Validated locally: `ruby -c` → `Syntax OK`; `brew style Casks/apfelbindung.rb` → no offenses; offline Homebrew auditor → `AUDIT OK`; instructions in [docs/homebrew-cask.md](docs/homebrew-cask.md). The cask URL points to the arm64 asset in the current `v4.0.1` GitHub release. **Publication to a tap and submission to Homebrew Cask are manual and blocked** until a signed and notarized build exists; no external repo or credentials were created/used. |
| **Update check** | ✅ | On-demand GitHub Releases API check in **Settings → Updates** (ephemeral URLSession, HTTPS only, no embedded token); downloads and redirects restricted to expected GitHub release hosts; a published `.sha256` is required and verified before download completes and before **Open Installer** is enabled; actual received size/Content-Length enforced against the package limit; mismatch/oversized packages removed; offline/rate-limit/invalid responses handled; unit/logic coverage (US-31). No automatic launch-time check. |
| **Tests** | ✅ | `./Tools/LogicTests/run.sh` passes **2505/2505 checks** (2026-12-15) covering protocol packets, v8 connection packet, connection admission/certificate-pinning gates, pairing/certificate binding, transfer/SMS/MMS paths, contacts (including no remote prompt), media/volume, remote input/presenter/digitizer/input sharing, SFTP port/no-auto-mount, outgoing notification sources/loop guard, updater host/checksum/size rules, discovery tcpPort parsing, log redaction and 8-language picker/runtime checks. XCTest target (`ApfelbindungTests`) in the shared scheme passes **120 tests, 0 failures** locally with `xcodebuild test -project Apfelbindung.xcodeproj -scheme Apfelbindung -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`; `LocalizationTests` covers all 843 keys × 8 languages, preferences category labels/bar, and picker/fallback/persistence/immediate runtime lookup. |
| **CI** | 🚧 | `.github/workflows/build.yml` runs `./Tools/LogicTests/run.sh`, `xcodebuild test`, a Debug build, and a Release build with `CODE_SIGNING_ALLOWED=NO`; `.github/workflows/release.yml` is a manual (`workflow_dispatch`) artifact-only `.pkg` + checksum build with no publishing. Workflows validated locally; remote GitHub Actions run for this release has not been verified. |
| **Localization** | ✅ | `Localizable.xcstrings` (843 keys) and `InfoPlist.xcstrings` (1 key) cover **8 languages**: Español, English, Français, Deutsch, Português, Italiano, 日本語 and 简体中文 (`zh-Hans`), with English fallback and format-specifier equality checked by `LocalizationTests` and T47 logic tests. **System** is the default (first supported macOS preferred language, unsupported → English); **Settings → General → Language** offers System + 8 languages and applies immediately without restart across open windows, menu bar/menus, alerts and dynamic strings; selection persists; Preferences uses a wrapping custom top category bar (General/Devices/Plugins/Permissions/Updates/Privacy/About) instead of `TabView`, keeping all categories visible in every language including `zh-Hans` and long labels. Packaged app includes all 8 `CFBundleLocalizations` and 8 `.lproj` folders; both built 4.0.1 packages were verified to contain 843 `Localizable.strings` keys per language plus `InfoPlist.strings`. Real UI language-switch screenshots remain pending user E2E. |
| **Permissions onboarding** | ✅ | Onboarding covers Notifications, Android 15 OTP/SMS, Accessibility, Input Monitoring (Input Sharing only), Contacts, Screen Recording note, secure identity, Launch at Login, and optional Tailscale IP; Permissions panel can re-check/request/open settings; app remains usable with optional permissions denied. |
| **Branding** | ✅ | Original Apfelbindung icon and menu bar/About assets; 4.0.1 copyright attribution in README and About leads with **Eduardo Grendi Molina** and keeps credit for the original **KonnectMac** project by **Aryaraj Singh** and KDE Connect. |
| **Docs** | ✅ | README, ROADMAP, user guide, FAQ/troubleshooting, KonnectMac migration, privacy note, unsigned install, Homebrew cask guide, notifications/clipboard guide and the exhaustive [E2E test guide](docs/e2e-test-guide.md) are in the repository; local link/anchor validation performed on the current tree. Commands were exercised for build, tests, packaging, checksum, and cask syntax; manual install over a running app was not executed on this machine. Docs reflect 4.0.1, arm64 default, manual universal opt-in, macOS 26 Intel-component warning, 8 languages/immediate picker, 843 keys, 2505/120 test counts and recorded re-reviews. |
| **Privacy** | ✅ | [docs/privacy.md](docs/privacy.md) documents LAN/Tailscale-only traffic, no telemetry/crash reporting, local data paths, redacted logs (no verification key/timestamp, raw URL path/query or malformed packet preview; 0700 dir/0600 log file), optional permissions requested only from local user actions (remote contact requests never prompt), supported experimental outgoing notification sources (test + file-received, loop guard fed by incoming notifications), on-demand GitHub API with required checksum and restricted hosts, and memory-only SFTP credentials with pending-only incoming sessions; in-app Privacy panel matches. Log redaction/call-site checks covered by logic and XCTest suites. |
| **Real-device E2E** | ⏳ | The exhaustive real-device matrix in [docs/e2e-test-guide.md](docs/e2e-test-guide.md) (25 plugin rows PL-01…PL-25, 13 core flows CORE-01…CORE-13, 226 button/control IDs BTN-001…BTN-226, 15 alert/error states ERR-01…ERR-15 and 13 language checks LANG-01…LANG-13) is **pending user execution** with a real Android phone; every row starts PENDING USER and nothing here claims it passed. Record results in `.companion/local/reports/e2e-4.0.md`. No Linux desktop peer is confirmed; a second device is needed for multi-device rows. |
| **Crash reporting** | ❌ | Deliberately omitted to stay dependency-free and private; the local rotating redacted log is the diagnostic mechanism. |

### Rosetta / Intel verification note

The default 4.0.1 build and package are **`arm64`-only** by user decision (2026-12-15)
because macOS 26 warns that Intel (`x86_64`) components will soon be deprecated. The 4.0.1
optional universal artifact `Apfelbindung-4.0.1-universal.pkg` (SHA-256
`45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`) was verified by
`lipo -archs` (`x86_64 arm64`), `Distribution` metadata (`4.0.1`,
`hostArchitectures="arm64,x86_64"`) and an isolated Rosetta `x86_64` launch smoke
(`arch -x86_64`: alive >4 s, zero stdout/stderr, isolated log, clean termination). The
previous Rosetta 2 slice-launch evidence (`arch -x86_64`, `Code Type: X86-64 (translated)`,
version 4.0.0) belongs to the superseded 4.0.0 universal-default artifact; the 4.0.0 optional
`Apfelbindung-4.0.0-universal.pkg` was verified by build/`lipo`/metadata (`x86_64 arm64`,
version 4.0.0) only and was not launch-smoked. Intel real hardware smoke remains
**blocked/unexecuted** (no Intel Mac available) and is not reported as passed.

### Public availability checklist (current status)

1. ⏳ Green CI on `stable` (`build.yml`) and manual `.pkg` build (`release.yml`): workflows are
   updated and validated locally; the remote GitHub Actions run for this release has not been
   verified. `build.yml` runs the logic tests, XCTest suite, and Debug/Release builds;
   `release.yml` is manual artifact-only and publishes nothing.
2. ✅ 4.0.1 default `arm64` package `Apfelbindung-4.0.1.pkg` (**3,472,020 bytes**, 3.3 MB,
   SHA-256 `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`) was rebuilt,
   checksummed (`OK`), metadata-verified (`4.0.1`, `hostArchitectures="arm64"`, `lipo -archs`
   = `arm64`, 8 locales × 843 keys, ad-hoc app signature valid, unsigned package) and passed an
   isolated arm64 launch smoke. Manual universal opt-in
   (`BUILD_ARCHS=universal ./build-pkg.sh` → `Apfelbindung-4.0.1-universal.pkg`,
   **6,580,249 bytes**, 6.3 MB, SHA-256
   `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`) was also built and
   verified (`lipo -archs` = `x86_64 arm64`, `hostArchitectures="arm64,x86_64"`, isolated
   Rosetta `x86_64` launch smoke) without overwriting the arm64 artifact. The published 4.0.0
   release included `Apfelbindung-4.0.0.pkg`, built and launch-smoked on Apple Silicon with
   `lipo -archs` = `arm64` and 8 packaged locales verified. The arm64 and optional universal
   `.pkg` + `.sha256` assets are published in the current `v4.0.1` release. **Intel real
   hardware smoke is blocked** (no hardware) and macOS 26 deprecates `x86_64` components.
3. ⛔ Signed `.pkg` + notarized app: **excluded by user decision (2026-12-14)**. Unsigned
   install flow documented; right-click/Open Anyway still needed.
4. 🚧 Homebrew cask: file in repo at version 4.0.1 with SHA-256
   `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641` matching
   `Apfelbindung-4.0.1.pkg.sha256`; `ruby -c` (`Syntax OK`), `brew style` (no offenses) and
   offline auditor (`AUDIT OK`) pass; tap publication and Homebrew Cask submission are manual
   and blocked until a signed+notarized release exists.
5. ⏳ Full real-device test matrix (Android 13/14/15/16 × macOS 14/15/26, LAN and Tailscale,
   sleep/wake, pairing issue #3 repeat flow, unpair/repair, optional/experimental features,
   multi-phone, 8-language switch and every button in the E2E guide) and real Linux peer
   pairing where available: **pending**, not claimed passed. Independent security post-S18
   re-review is recorded **PASS** (no open Critical/High); QA post-S18 re-review verified fixes
   statically with no open Critical/High/Medium, closure not recommended until E2E.
6. ✅ README, ROADMAP, user guide, FAQ/troubleshooting, migration guide, privacy note, cask
   instructions and exhaustive E2E test guide are in the repository and locally link-checked.
7. ✅ Current release `v4.0.1` (title **Apfelbindung 4.0.1**) is published at
   [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1)
   with all four assets: `Apfelbindung-4.0.1.pkg` + `Apfelbindung-4.0.1.pkg.sha256` (default
   arm64) and `Apfelbindung-4.0.1-universal.pkg` +
   `Apfelbindung-4.0.1-universal.pkg.sha256`. Its package evidence is recorded above. The
   previous release `v4.0.0` remains published at
   [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0).

---

## 4. Milestones

| Milestone | Contents | Status |
|-----------|----------|--------|
| **v3.1 — Quick wins** | SMS attachments, clipboard files, connectivity report, find this device, lock device, screensaver inhibit, capability audit | ✅ implemented in 4.0.0 |
| **v3.2 — Audio & media** | System volume, remote system volume, media control (MPRIS), media remote, now-playing UI | ✅ implemented in 4.0.0 |
| **v3.3 — Remote input** | Mousepad + remote keyboard + presenter, Accessibility onboarding, digitizer, input sharing | ✅ implemented in 4.0.0 |
| **v4.0 — Full parity** | Run commands, contacts, MPRIS, v8 pre-TLS connection packet, multi-device UI/stores, clipboard files, SFTP, experimental send notifications, extras, tests/CI, 8 languages + immediate selector, arm64 default package, manual universal opt-in, docs/FAQ/E2E guide, cask, local `.pkg` | ✅ published as v4.0.0; pending real-device E2E listed above |
| **v4.0.1 — Patch release** | Eduardo Grendi Molina copyright attribution (README/About, 843 keys), capability gating + Android-compatible Run Commands mock, version/docs/cask bump | ✅ published as v4.0.1 (title **Apfelbindung 4.0.1**) with arm64 + universal packages/checksums; pending real-device E2E listed above |
| **Later / optional** | Virtual monitor (not applicable on macOS), global Mac→phone notification capture (no public API; limited experimental version only), outbound MMS attachments | ❌ out of scope for 4.0 |

Release readiness (signing/notarization, universal binary, cask, updater, tests, localization)
is tracked here for each release. Signing and notarization are excluded by the user's decision;
the remaining items are tracked above with honest status.

---

## 5. Implementation notes (as built)

**Remote input (mousepad / keyboard / presenter).** Normalizes phone `dx`/`dy` to the active
screen, posts `CGEvent` mouse moves/clicks/scrolls and Unicode key events to
`kCGHIDEventTap`, gates on Accessibility (`CGPreflightPostEventAccess` /
`CGRequestPostEventAccess`), and shows the permission state without simulating success.
Explicit Accessibility/Input Monitoring requests activate the app, trigger the real system
prompt (`AXIsProcessTrustedWithOptions` prompt + `CGRequestPostEventAccess`, or
`CGRequestListenEventAccess`), refresh status, and open the matching System Settings pane when
still not granted; launch preflight never prompts. Presenter pointer packets (`kdeconnect.presenter`
`dx`/`dy`/`stop`) drive a transparent click-through always-on-top red-dot overlay on the active
screen (aspect-ratio-scaled normalized 0…1, 500 ms auto-hide, stop cleanup) without moving the
Mac cursor or requiring Accessibility. Slide/fullscreen/escape/zoom keys arrive through
`kdeconnect.mousepad.request` specialKey 8/9/25/14 or Ctrl +/- via RemoteKeyboardPlugin, and
MousepadPlugin updates the observable presenter session/action state; the presenter window keeps
local controls and exit/close/disconnect cleanup.

**System volume.** Uses CoreAudio default output device properties for volume/mute and
stream controls, with property change handling to keep UI/phone in sync; encodes Android-compatible
`sinkList` entries (`name`, non-empty `description`, `volume`, `muted`, `maxVolume: 100`,
`enabled: true`), accepts `sinkList`/`sinks`/`streams`, handles `requestSinks` (legacy `request`),
and matches phone volume/mute commands by sink name; missing devices show a controlled
empty/error state.

**Media control.** Uses guarded MediaRemote calls (`MRMediaRemoteSendCommand` /
`MRMediaRemoteGetNowPlayingInfo`) loaded dynamically; every call degrades gracefully when the
private framework is unavailable. Host responses use `playerList`, `pos`, `volume`, `rate` and
capability flags so Android MprisPlugin lists and controls the Mac player; MPRIS remote requests
are split into `requestPlayerList`, per-player `requestNowPlaying`, and action-only `{player,
action}` packets (never combining `action` with `requestNowPlaying`, which Android returns early
on), auto-selecting the first/active player and parsing Android metadata/capabilities.

**Lock device.** Uses guarded SecurityAgent lock (`SACLockScreenImmediate`) with a documented
fallback and never claims success when the mechanism is unavailable. Locking the phone is a
`kdeconnect.lock.request` packet.

**Contacts.** Uses `CNContactStore` with `NSContactsUsageDescription`; answers vCard/UID
requests and builds a phone→name index for SMS and notification enrichment, refreshed on
`CNContactStoreDidChange`; denied permission keeps the app working and never logs contact data.

**Run commands.** Stores a JSON list in Application Support (atomic writes, validation, max
100 commands), executes with `Process` (no shell), streams stdout/stderr with per-stream
truncation, times out after 30s, and requires explicit Mac confirmation for flagged commands.
Wire-compatible with KDE Connect Android `RunCommandPlugin`: list body uses `commandList` as a
JSON string of `key -> {name, command}` with `canAddCommand: false`; requests accept
`requestCommandList`, `stop`, `setup` (ignored) and `key` (legacy `command`); output uses
incrementing integer execution IDs with `commandStarted`, chunked 5-line `commandOutput`
(`stdout`/`stderr` arrays) and `commandFinished` (`success`, `exitCode`), including failed
finished packets for denied/cancelled/launch failures. The Commands view offers a **Mock
phone request** card that creates safe/confirmation `/bin/echo` samples and sends the same
`kdeconnect.runcommand.request` `key` packet through the same `RunCommandPlugin.handle` path
as Android.

**SFTP.** Detects `sshfs` rather than bundling an SSH library; requests browsing from a paired
device and mounts returned connection details under a confined directory with password passed
via stdin (`-o password_stdin`), never in logs or a shell command line.

**Send notifications (Mac → phone).** Experimental and off by default; supported local sources
are the test notification and file-received alerts, encoded and sent with a live loop guard fed
by incoming remote notification IDs. No Accessibility scraping, Notification Center database
access, other-app notification capture, or phone-notification mirroring.

**Logging.** Central `LogRedactor` runs on every `KLog.log` line before writing the local
rotating log (2 MB max active file, one `.1` backup; directory `0700`, file `0600`), and is
covered by `T44` logic and XCTest tests. Call-site tests ensure pairing verification keys and
timestamps, raw shared URL paths/queries, and malformed packet previews are not logged.

---

## 6. Verification matrix

Automated logic tests cover protocol/policy gates; real-device rows remain pending in the E2E
report until executed with a real phone (and a real Linux peer, if available).

| Scenario | Expected | Automated status | Real-device status |
|----------|----------|------------------|--------------------|
| Pair over LAN | Verification key matches on both sides | ✅ pairing policy/key tests | ⏳ pending phone E2E |
| Pair over Tailscale / direct IP | Direct IP connection works without UDP broadcast | ✅ direct-connect/connection-packet tests | ⏳ pending phone E2E |
| Pairing edge cases (#3) | Repeat accept/reject/cancel/unpair/re-pair completes or times out cleanly | ✅ timeout/replay/pinning tests | ⏳ pending phone retest |
| Unpair / re-pair | New certificate pinned, old one rejected | ✅ `ConnectionSecurityPolicy`/`PairingState` tests | ⏳ pending phone E2E |
| Mac sleeps / wakes | Reconnect within seconds, no manual restart, no re-pair | ✅ reconnect/keepalive policy tests | ⏳ pending phone E2E |
| Phone reboots | Automatic reconnection once discovery resumes | ✅ reconnect policy tests | ⏳ pending phone E2E |
| Android 15+ | OTP/SMS visible after `appops` grant | — | ⏳ pending phone E2E |
| Two phones | Both listed, independent plugin state and message threads | ✅ per-device state/isolation logic tests | ⏳ pending two-phone E2E |
| Large file transfer | Completes with correct checksum (or fails cleanly) | ✅ payload/transfer/checksum tests | ⏳ pending phone E2E |
| Optional / experimental plugins | SFTP missing-sshfs, outgoing notifications off-by-default, remote input permission gating, media/volume protocol flow | ✅ policy/state tests including Android-compatible MPRIS/systemvolume packets | ⏳ pending phone E2E |
| 8 languages + immediate picker | System default / picker applies immediately, no raw keys, English fallback, all Preferences categories stay visible in every language | ✅ 843 keys × 8 languages, category-bar labels/static tests, picker/runtime/persistence tests | ⏳ pending manual UI screenshots (LANG-01…LANG-13) |
| Default arm64 package | `Apfelbindung-4.0.1.pkg` arm64-only, checksum OK, isolated launch smoke | ✅ 4.0.1 package built, verified and published in the current `v4.0.1` release (SHA-256 `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`, 3,472,020 bytes, `lipo` `arm64`, metadata `4.0.1`, 8 locales × 843 keys, isolated arm64 launch smoke) | ⏳ pending user install/Gatekeeper (CORE-10) |

See [README.md](README.md) for current commands, [docs/e2e-test-guide.md](docs/e2e-test-guide.md)
for the exhaustive real-device checklist and [docs/faq.md](docs/faq.md) for known 4.0.1
limitations.
