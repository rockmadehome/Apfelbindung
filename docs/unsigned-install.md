# Installing an unsigned build

Apfelbindung 4.0.0 is distributed as an **ad-hoc signed, non-notarized** `.pkg`. macOS
Gatekeeper will warn on first install. This is expected, not a corrupted download. Code
signing and notarization are excluded by the current 4.0.0 scope decision.

> Only download releases from
> **[github.com/rockmadehome/Apfelbindung/releases](https://github.com/rockmadehome/Apfelbindung/releases)**
> and verify the SHA256 checksum published with the release. The local 4.0.0 package built by
> `./build-pkg.sh` ships with `Apfelbindung-4.0.0.pkg.sha256`; 4.0.0 is not published by that
> script.

> **Architecture:** the default `Apfelbindung-4.0.0.pkg` is **Apple Silicon (`arm64`) only**.
> Intel Macs need the optional manual universal build `BUILD_ARCHS=universal ./build-pkg.sh` →
> `Apfelbindung-4.0.0-universal.pkg` (with its own `.sha256`). macOS 26 warns that Intel
> (`x86_64`) components will soon be deprecated, and Intel hardware verification is not
> available. On an Intel Mac use the `-universal` package name and checksum in the commands
> below.

## 1. Verify the download

If both files are in the same directory (for example `~/Downloads`):

```bash
cd ~/Downloads
shasum -a 256 -c Apfelbindung-4.0.0.pkg.sha256
```

A successful check prints `Apfelbindung-4.0.0.pkg: OK`. You can also compare the hash directly:

```bash
shasum -a 256 ~/Downloads/Apfelbindung-4.0.0.pkg
```

Compare the output with the `.pkg.sha256` file attached to the same release (or generated next
to the local package). Do not install the package if the checksums differ.

## 2. Allow the installer

### Option A — System Settings (recommended)

1. Double-click the `.pkg`. macOS blocks it.
2. Open **System Settings → Privacy & Security**.
3. Scroll to **Security** and click **Open Anyway** next to the Apfelbindung warning.
4. Authenticate and confirm.

### Option B — Finder

1. Control-click (or right-click) the `.pkg`.
2. Choose **Open**.
3. Click **Open** in the confirmation dialog.

### Option C — Terminal

```bash
xattr -d com.apple.quarantine ~/Downloads/Apfelbindung-4.0.0.pkg
sudo installer -pkg ~/Downloads/Apfelbindung-4.0.0.pkg -target /
```

If Terminal says the quarantine attribute does not exist, the file was not quarantined;
continue with the `installer` command.

## 3. First launch

1. Open **Apfelbindung** from `/Applications`.
2. Allow **Local Network** access when prompted.
3. Allow **Notifications** when prompted.
4. Complete onboarding and pair with KDE Connect on your phone.

If macOS blocks the app on first launch, repeat the **Open Anyway** flow for
`/Applications/Apfelbindung.app`.

To confirm the installed version:

```bash
plutil -p /Applications/Apfelbindung.app/Contents/Info.plist | grep CFBundleShortVersionString
```

It should report `"4.0.0"`.

## Troubleshooting

### “Apfelbindung is damaged and can’t be opened”

This is Gatekeeper’s generic message for a quarantined unsigned app. Remove the quarantine
flag and open it again:

```bash
xattr -dr com.apple.quarantine /Applications/Apfelbindung.app
open /Applications/Apfelbindung.app
```

### “Apfelbindung-4.0.0.pkg cannot be opened because it is from an unidentified developer”

Use **System Settings → Privacy & Security → Open Anyway**, or Option C above.

### The app opens but notifications do not appear

macOS treats a new bundle ID as a new app. Open **System Settings → Notifications →
Apfelbindung** and enable notifications. If it is not listed, quit and reopen the app, then
accept the permission prompt.

### The app does not find the phone

This is unrelated to signing. Check that both devices are on the same network, that KDE
Connect is installed on the phone, and that Local Network access is allowed for Apfelbindung.
See the [User guide](user-guide.md) and [FAQ](faq.md) for discovery, Tailscale/direct IP,
permissions, and pairing troubleshooting.

## Uninstall

Run the uninstall script from a repository checkout:

```bash
./uninstall.sh
```

Or remove `/Applications/Apfelbindung.app` and `~/Library/Application Support/Apfelbindung`
manually. See the [User guide](user-guide.md) for package receipt and LaunchAgent cleanup.
