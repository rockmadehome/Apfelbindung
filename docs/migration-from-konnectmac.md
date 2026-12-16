# Migrating from KonnectMac

Apfelbindung is a fork of [KonnectMac](https://github.com/aryarajsingh/KonnectMac). It uses a
different bundle identifier and a separate local identity, so an existing KonnectMac pairing
cannot be reused. This guide explains a clean migration. Apfelbindung 4.0.1 keeps credit for
the original KonnectMac project by Aryaraj Singh and adds the Eduardo Grendi Molina copyright
attribution in the README and About tab, together with the capability gating and
Android-compatible Run Commands mock.

## Why re-pair?

- **Bundle identifier:** Apfelbindung uses `com.apfelbindung.app`; upstream KonnectMac used
  `com.konnectmac.app`. macOS stores preferences, notification permissions, and app data per
  bundle identifier.
- **New TLS identity:** Apfelbindung generates its own local certificate and app-specific
  keychain on first launch.
- **Certificate pinning:** paired devices are pinned to the certificate confirmed during
  pairing, so the phone must pair with the new Apfelbindung identity.

## Recommended migration steps

1. **Quit KonnectMac (and any older Apfelbindung instance).**
2. **Uninstall the old app and local data.** From a checkout of this repository, run:

   ```bash
   ./uninstall.sh
   ```

   This script quits both apps, removes `/Applications/Apfelbindung.app` and
   `/Applications/KonnectMac.app`, and deletes their local Application Support, Caches, and
   preferences, including legacy `com.konnectmac.app` settings and LaunchAgent entries. If you
   want to keep any local files, copy them out before running it. See
   [Privacy](privacy.md#data-stored-locally-on-this-mac) for the local paths involved and the
   [User guide](user-guide.md#troubleshooting-and-uninstall) for manual/package receipt
   cleanup.
3. **Install Apfelbindung 4.0.1.** The default package is **Apple Silicon (`arm64`) only**.
   Download `Apfelbindung-4.0.1.pkg` and its checksum from the current
   [GitHub Release](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1), verify
   the checksum and follow [Installing an unsigned build](unsigned-install.md) for Gatekeeper,
   then install `Apfelbindung-4.0.1.pkg` (on an Intel Mac, download the optional universal
   release asset `Apfelbindung-4.0.1-universal.pkg` with its own `.sha256`, or build it
   manually with `BUILD_ARCHS=universal ./build-pkg.sh`; macOS 26 warns that `x86_64`
   components will soon be deprecated, and Intel hardware is unverified):

   ```bash
   cd ~/Downloads
   shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256
   sudo installer -pkg Apfelbindung-4.0.1.pkg -target /
   ```

4. **Remove the old computer entry on the phone.** Open KDE Connect on the phone, find the old
   KonnectMac computer entry if it is still listed, and choose **Unpair** / remove it.
5. **Launch Apfelbindung and complete onboarding.** Grant **Notifications** again (the new
   bundle ID starts with fresh notification permission) and any optional permissions you want
   (**Accessibility**, **Input Monitoring**, **Contacts**; Screen Recording is optional and not
   required for core presenter control). The app creates a new local identity and app-specific
   keychain automatically.
6. **Pair the phone with Apfelbindung.** Select the Mac in KDE Connect on the phone (or click
   **Pair** in Apfelbindung), compare the verification key on both sides, and accept. If UDP
   discovery is unavailable, use **Settings → Devices → Connect by IP** with the Mac/phone IP
   or Tailscale address.
7. **Recreate personal configuration.** Settings, per-device plugin toggles, notification app
   filters, remote commands, SMS cache, and remote input preferences from KonnectMac are not
   migrated. Configure them in **Settings** for the new Apfelbindung device. The interface
   language defaults to **System** (following macOS); you can pick **System** or any of 8
   languages in **Settings → General → Language**, applied immediately without restart.

## Upgrading from Apfelbindung 3.x to 4.0.1

If you already use Apfelbindung 3.x (which uses the same bundle identifier
`com.apfelbindung.app`), you do **not** need to re-pair:

1. Quit Apfelbindung.
2. Verify and install `Apfelbindung-4.0.1.pkg` as described above.
3. Launch Apfelbindung; your existing identity, pinned devices, settings, and caches remain.
   New plugins are added with their defaults (SMS and experimental Send Notifications are off
   by default; the other new plugins are enabled per device and can be toggled in **Settings →
   Plugins**).
4. If you want the new permissions, review **Settings → Permissions** (Permissions, Remote
   Input, Contacts) and grant them as needed.

## Notes and limitations

- Apfelbindung 4.0.1 is currently ad-hoc signed and not notarized; Gatekeeper steps are
  expected after migration/installation. Signing and notarization are excluded by the current
  scope decision.
- Public releases are published at
  [github.com/rockmadehome/Apfelbindung/releases](https://github.com/rockmadehome/Apfelbindung/releases):
  `v4.0.1` is the current release (title **Apfelbindung 4.0.1**) at
  [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1),
  with `Apfelbindung-4.0.1.pkg` + `.sha256` (default arm64) and
  `Apfelbindung-4.0.1-universal.pkg` + `.sha256` (optional universal); `v4.0.0` is the
  previous published release. The default `Apfelbindung-4.0.1.pkg` (arm64, **3,472,020
  bytes**, 3.3 MB, SHA-256
  `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`) and the optional universal
  `Apfelbindung-4.0.1-universal.pkg` (**6,580,249 bytes**, 6.3 MB, SHA-256
  `45d6e5b5203d23f4dc7c907d31c7222d3879831334fa735182a861fc0de2ad79`, `lipo -archs` =
  `x86_64 arm64`, isolated Rosetta `x86_64` launch smoke passed) can also be generated
  locally with `./build-pkg.sh` and `BUILD_ARCHS=universal ./build-pkg.sh`.
- Keeping both KonnectMac and Apfelbindung installed at once is not recommended: they are
  separate KDE Connect identities and may both respond to discovery.
