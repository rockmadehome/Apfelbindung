# Apfelbindung — KDE Connect parity & release roadmap

Last reviewed: **December 2026** (Apfelbindung **4.0.0**, `alpha`), against `kdeconnect-kde`
(`master`), `kdeconnect-android` (`master`), and the current state of this fork.

This document answers two questions:

1. **What is missing** to reach feature parity with the KDE Connect desktop client?
2. **What is missing** to make Apfelbindung properly distributable?

Status legend: ✅ done · 🚧 partial · ⏳ pending · ⛔ excluded/blocked · ❌ not applicable on macOS

---

## 1. Feature parity

**Score: 24 of 25 areas implemented in code; 1 not applicable on macOS. Real-device E2E
verification remains pending and is not claimed as passed.**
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
| 14 | Presenter | `presenter` · `kdeconnect.presenter` | ✅ | Slide/navigation keys plus a presenter status window with local exit and disconnect cleanup; Accessibility gated. |
| 15 | Media control | `mpriscontrol` · `kdeconnect.mpris` | ✅ | Phone controls Mac player via guarded MediaRemote; now-playing UI; controlled unavailable state. |
| 16 | Media remote | `mprisremote` · `kdeconnect.mpris.request` | ✅ | Show and control the phone's player; empty state and cleanup on disconnect. |
| 17 | System volume | `systemvolume` · `kdeconnect.systemvolume`, `.request` | ✅ | CoreAudio default output volume/mute and remote phone streams; synchronized UI and controlled empty/error states. |
| 18 | Remote system volume | `remotesystemvolume` · same packets, reverse | ✅ | Reactive per-device facade/stream controls in the device overview; same volume packet handling. |
| 19 | Run commands | `runcommand` / `remotecommands` · `kdeconnect.runcommand`, `.request`, `.output` | ✅ | Persistent JSON list, `Process` with explicit absolute/`~/` executable and arguments (no shell), confirmation dialog on the Mac, output/exit/stderr display, unknown rejection, timeouts and truncation. |
| 20 | SFTP | `sftp` · `kdeconnect.sftp.request` | ✅ | Optional `sshfs`/macFUSE integration; paired-only browsing request then explicit local mount/unmount; incoming session details stored pending (never auto-mounted); validated session port passed to `sshfs`; confined to Application Support; memory-only credentials; no in-app SFTP server (phone-initiated server requests reported unsupported). |
| 21 | Digitizer | `digitizer` · `kdeconnect.digitizer`, `.session` | ✅ | Absolute coordinates, pressure, click/tool states, Accessibility gated, malformed/out-of-range rejection, session cleanup. |
| 22 | Send notifications | `sendnotifications` · `kdeconnect.notification` (outgoing) | ✅ experimental | Disabled by default at plugin and per-device levels; supported local sources are the test notification and file-received alerts; no other-app scraping or phone-notification mirroring; incoming remote notification IDs are recorded by the live loop guard so echo is blocked. |
| 23 | Screensaver inhibit | `screensaver-inhibit` · reactive, no packet type | ✅ | Ref-counted `IOPMAssertion` while remote input is active; released on stop/disconnect/quit; failure logged without blocking input. |
| 24 | Input sharing | `shareinputdevices` / `shareinputdevicesremote` · `kdeconnect.shareinputdevices`, `.request` | ✅ | Listen-only event tap with Accessibility + Input Monitoring gating, explicit kill switch, immediate release on disable/disconnect/stop/quit. |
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
| Pairing edge cases (issue #3) | 🚧 | Implementation and logic tests complete: 30s outgoing timeout, attempt tokens, stale timeout/retry no-ops, cancel, duplicate dialogs, timestamp freshness window, persisted consumed timestamps, UI leaves pairing state. **Real Android phone repeated accept/reject/cancel/unpair/re-pair retest is still pending** in the real-device E2E run and is not claimed as passed. |
| Security hardening | ✅ | Certificate pinning is enforced at the TLS connection boundary before identity/onTLSReady/read-loop dispatch; outgoing paired connections verify the pinned cert immediately after handshake; non-identity packets are held/rejected until peer auth resolves; pre-TLS and UDP identities are provisional only (no session displacement or metadata persistence); `handlePacket` and `Device.handlePacket` require a current TLS, certificate-pinned paired connection; stopped plugins are cleared; pairing confirmations are bound to the exact certificate shown/sent and pinned atomically before `pair=true`; unpair rejects the old cert and re-pair needs a new confirmation/pin (F-01/F-02 fixes). Updater requires a published checksum, restricts hosts/redirects, and enforces actual byte size; SFTP never auto-mounts, uses the session port, no shell, credentials memory-only; logs exclude verification keys, raw shared URLs and packet previews with 0700/0600 log permissions; Contacts never prompts remotely. Regression tests cover the gating/pairing state machines (US-27). |
| Independent security review | ✅ report / ⏳ re-review | S17 review completed and recorded (`.companion/local/reports/security-4.0.md`): 1 critical, 1 high, 2 medium, 2 low findings. All findings were fixed in S18 with regression tests. An independent re-review after the fixes has not yet been recorded, so no "review passed" claim is made yet. |
| Independent QA review | ✅ report / ⏳ re-check | S16 review completed and recorded (`.companion/local/reports/qa-4.0.md`): critical/high connection/pairing findings plus QA F-01..F-09. Fixes and tests landed in S18; independent re-check and the real-device E2E matrix remain pending. |

---

## 3. Release readiness

| Item | Status | Notes |
|------|--------|-------|
| **Version 4.0.0** | ✅ | `MARKETING_VERSION = 4.0.0` in Debug and Release project configurations; bundle id `com.apfelbindung.app`; ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`) preserved; app `Info.plist`, built `.app`, package `PackageInfo`/`Distribution`, and package filename all report 4.0.0. |
| **Local 4.0.0 package** | ✅ | S18 rebuild: `./build-pkg.sh` builds universal Release and writes `Apfelbindung-4.0.0.pkg` (5.7 MB) + valid `Apfelbindung-4.0.0.pkg.sha256`; `shasum -a 256 -c` prints `Apfelbindung-4.0.0.pkg: OK`; package `Distribution` shows version `4.0.0` and `hostArchitectures="arm64,x86_64"`. Artifacts stay untracked and unpublished. Install/launch smoke remains part of closing S19/E2E. |
| **Universal binary** | 🚧 | Release binary built for both slices; `lipo -archs` reports `x86_64 arm64` after the S18 rebuild (verified in built app). **Intel real hardware smoke is blocked** (no Intel Mac available) and is not reported as passed. Rosetta 2 launched the rebuilt x86_64 slice under an isolated `CFFIXED_USER_HOME`; `vmmap` reported `Code Type: X86-64 (translated)` / `Version: 4.0.0 (1)` before the check terminated it; this is a slice launch check only, not full UI/interaction validation or a substitute for real Intel hardware. |
| **Code signing** | ⛔ | Excluded by user decision (2026-12-14). App remains ad-hoc signed; no Developer ID/notarization scripts or credentials were added. |
| **Notarization** | ⛔ | Excluded by user decision (2026-12-14); unsigned install flow is documented in [docs/unsigned-install.md](docs/unsigned-install.md). |
| **Homebrew cask** | 🚧 | `Casks/apfelbindung.rb` updated for 4.0.0 with the S18 rebuilt package SHA-256, GitHub release URL, Sonoma minimum, pkg installer stanza with `pkgutil: "com.apfelbindung.app"` uninstall, zap paths, and unsigned caveats. Local `ruby -c`, `brew style`, and offline Homebrew auditor (`AUDIT OK`) passed after the update (verified S18); instructions in [docs/homebrew-cask.md](docs/homebrew-cask.md). **Publication to a tap and submission to Homebrew Cask are manual and blocked** until a signed and notarized build exists (plus separate release approval); no external repo or credentials were created/used. |
| **Update check** | ✅ | On-demand GitHub Releases API check in **Settings → Updates** (ephemeral URLSession, HTTPS only, no embedded token); downloads and redirects restricted to expected GitHub release hosts; a published `.sha256` is required and verified before download completes and before **Open Installer** is enabled; actual received size/Content-Length enforced against the package limit; mismatch/oversized packages removed; offline/rate-limit/invalid responses handled; unit/logic coverage (US-31). No automatic launch-time check. |
| **Tests** | ✅ | `./Tools/LogicTests/run.sh` passes **2220/2220 checks** covering protocol packets, v8 connection packet, connection admission/certificate-pinning gates, pairing/certificate binding, transfer/SMS/MMS paths, contacts (including no remote prompt), media/volume, remote input/presenter/digitizer/input sharing, SFTP port/no-auto-mount, outgoing notification sources/loop guard, updater host/checksum/size rules, discovery tcpPort parsing and log redaction. XCTest target (`ApfelbindungTests`) is present in the shared scheme and `xcodebuild test -project Apfelbindung.xcodeproj -scheme Apfelbindung -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO` passes **100 tests, 0 failures** locally (S18). |
| **CI** | 🚧 | `.github/workflows/build.yml` runs `./Tools/LogicTests/run.sh`, `xcodebuild test`, a Debug build, and a Release build with `CODE_SIGNING_ALLOWED=NO`; `.github/workflows/release.yml` is a manual (`workflow_dispatch`) artifact-only `.pkg` + checksum build with no publishing. Workflows validated locally; remote GitHub Actions run is pending a push (not done in this branch). |
| **Localization** | ✅ | `Localizable.xcstrings` and `InfoPlist.xcstrings` with English and Spanish; project build resources include both; EN/ES coverage checked in S13. |
| **Permissions onboarding** | ✅ | Onboarding covers Notifications, Android 15 OTP/SMS, Accessibility, Input Monitoring (Input Sharing only), Contacts, Screen Recording note, secure identity, Launch at Login, and optional Tailscale IP; Permissions panel can re-check/request/open settings; app remains usable with optional permissions denied. |
| **Branding** | ✅ | Original Apfelbindung icon and menu bar/About assets; attribution to KonnectMac and KDE Connect retained in README/About/license. |
| **Docs** | ✅ | README, ROADMAP, user guide, FAQ/troubleshooting, KonnectMac migration, privacy note, unsigned install, Homebrew cask guide, notifications/clipboard guide; local link validation performed. Commands were exercised for build, tests, packaging, checksum, and cask syntax; manual install over a running app was not executed on this machine. |
| **Privacy** | ✅ | [docs/privacy.md](docs/privacy.md) documents LAN/Tailscale-only traffic, no telemetry/crash reporting, local data paths, redacted logs (no verification key/timestamp, raw URL path/query or malformed packet preview; 0700 dir/0600 log file), optional permissions requested only from local user actions (remote contact requests never prompt), supported experimental outgoing notification sources (test + file-received, loop guard fed by incoming notifications), on-demand GitHub API with required checksum and restricted hosts, and memory-only SFTP credentials with pending-only incoming sessions; in-app Privacy panel matches. Log redaction/call-site checks covered by logic and XCTest suites. |
| **Real-device E2E** | ⏳ | The full Android real-phone matrix (including pairing issue #3 retest, two-phone multi-device behavior, and each optional/experimental feature) is pending execution with the user's phone and must be recorded honestly in the E2E report; nothing here claims it passed. No Linux desktop peer is confirmed. |
| **Crash reporting** | ❌ | Deliberately omitted to stay dependency-free and private; the local rotating redacted log is the diagnostic mechanism. |

### Rosetta / Intel verification note

Rosetta 2 is installed on this Apple Silicon test machine (`arch -x86_64 /usr/bin/true` exits 0),
and the S18-rebuilt binary contains both `x86_64` and `arm64` slices as reported by
`lipo -archs` (`x86_64 arm64`). Running the S18-rebuilt app binary with `arch -x86_64` under an
isolated `CFFIXED_USER_HOME` launched the x86_64 slice: the process stayed alive for the check
window, `vmmap` reported `Code Type: X86-64 (translated)` and `Version: 4.0.0 (1)`, and the
process was then terminated by the check. This was a process launch/architecture check, not an
interactive GUI smoke workflow, and it is **not** counted as Intel hardware verification; Intel
real hardware smoke remains blocked/unexecuted (no Intel Mac available).

### Public availability checklist (current status)

1. ⏳ Green CI on `stable` (`build.yml`) and manual `.pkg` build (`release.yml`): workflows are
   updated and validated locally; remote run is pending push. `build.yml` now runs the logic
   tests, XCTest suite, and Debug/Release builds; `release.yml` is manual artifact-only and
   publishes nothing.
2. 🚧 Universal binary built and verified by `lipo`; Apple Silicon local build verified; final
   arm64 launch smoke is scheduled in closing S19/E2E. **Intel real hardware smoke is blocked**
   (no hardware). Rosetta 2 launched the x86_64 slice for a process/architecture check only;
   it is not a substitute for Intel hardware verification.
3. ⛔ Signed `.pkg` + notarized app: **excluded by user decision (2026-12-14)**. Unsigned
   install flow documented; right-click/Open Anyway still needed.
4. 🚧 Homebrew cask: file in repo with updated S18 checksum and locally validated (`ruby -c`,
   `brew style`, offline audit `AUDIT OK`); tap publication and Homebrew Cask submission are
   manual and blocked until a signed+notarized release exists.
5. ⏳ Full real-device test matrix (Android 13/14/15/16 × macOS 14/15/26, LAN and Tailscale,
   sleep/wake, pairing issue #3 repeat flow, unpair/repair, optional/experimental features,
   multi-phone) and real Linux peer pairing where available: **pending**, not claimed passed.
   Independent QA/security reviews (S16/S17) were completed with findings; fixes landed in
   S18 and independent re-review after fixes is still pending.
6. ✅ README, ROADMAP, user guide, FAQ/troubleshooting, migration guide, privacy note and cask
   instructions are in the repository and locally link-checked.
7. ⏳ Release tag (`v4.0.0`) and assets with SHA256 checksum: **not created or published**;
   `Apfelbindung-4.0.0.pkg` + `.pkg.sha256` exist locally only and release publication requires
   separate approval.

---

## 4. Milestones

| Milestone | Contents | Status |
|-----------|----------|--------|
| **v3.1 — Quick wins** | SMS attachments, clipboard files, connectivity report, find this device, lock device, screensaver inhibit, capability audit | ✅ implemented in 4.0.0 |
| **v3.2 — Audio & media** | System volume, remote system volume, media control (MPRIS), media remote, now-playing UI | ✅ implemented in 4.0.0 |
| **v3.3 — Remote input** | Mousepad + remote keyboard + presenter, Accessibility onboarding, digitizer, input sharing | ✅ implemented in 4.0.0 |
| **v4.0 — Full parity** | Run commands, contacts, MPRIS, v8 pre-TLS connection packet, multi-device UI/stores, clipboard files, SFTP, experimental send notifications, extras, tests/CI, universal build, docs, cask, local `.pkg` | ✅ feature-complete on `alpha`; release blockers/pending E2E and reviews listed above |
| **Later / optional** | Virtual monitor (not applicable on macOS), global Mac→phone notification capture (no public API; limited experimental version only), outbound MMS attachments | ❌ out of scope for 4.0 |

Release readiness (signing/notarization, universal binary, cask, updater, tests, localization)
gates the first *public* release. Signing and notarization are currently excluded by the user's
decision; the remaining items are tracked above with honest status.

---

## 5. Implementation notes (as built)

**Remote input (mousepad / keyboard / presenter).** Normalizes phone `dx`/`dy` to the active
screen, posts `CGEvent` mouse moves/clicks/scrolls and Unicode key events to
`kCGHIDEventTap`, gates on Accessibility (`CGPreflightPostEventAccess` /
`CGRequestPostEventAccess`), and shows the permission state without simulating success.
Presenter reuses the input layer and adds a presenter status window with local exit.

**System volume.** Uses CoreAudio default output device properties for volume/mute and
stream controls, with property change handling to keep UI/phone in sync; missing devices show
a controlled empty/error state.

**Media control.** Uses guarded MediaRemote calls (`MRMediaRemoteSendCommand` /
`MRMediaRemoteGetNowPlayingInfo`) loaded dynamically; every call degrades gracefully when the
private framework is unavailable.

**Lock device.** Uses guarded SecurityAgent lock (`SACLockScreenImmediate`) with a documented
fallback and never claims success when the mechanism is unavailable. Locking the phone is a
`kdeconnect.lock.request` packet.

**Contacts.** Uses `CNContactStore` with `NSContactsUsageDescription`; answers vCard/UID
requests and builds a phone→name index for SMS and notification enrichment, refreshed on
`CNContactStoreDidChange`; denied permission keeps the app working and never logs contact data.

**Run commands.** Stores a JSON list in Application Support (atomic writes, validation, max
100 commands), executes with `Process` (no shell), streams stdout/stderr with per-stream
truncation, times out after 30s, and requires explicit Mac confirmation for flagged commands.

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
| Optional / experimental plugins | SFTP missing-sshfs, outgoing notifications off-by-default, remote input permission gating, media/volume degradation | ✅ policy/state tests | ⏳ pending phone E2E |

See [README.md](README.md) for current commands and [docs/faq.md](docs/faq.md) for known 4.0.0
limitations.
