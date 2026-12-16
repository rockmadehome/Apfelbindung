# Homebrew cask

`Casks/apfelbindung.rb` is the Homebrew cask definition for **Apfelbindung 4.0.1**. It is kept
in this repository so the package metadata and checksum can be reviewed alongside the app.
Apfelbindung 4.0.1 includes the Eduardo Grendi Molina copyright attribution in the README and
About tab, plus the previously added capability gating and Android-compatible Run Commands
mock.

> **Current publication status (2026-12-15): manual and blocked.** `v4.0.1` is the current
> release (title **Apfelbindung 4.0.1**) at
> [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1),
> with four assets: `Apfelbindung-4.0.1.pkg` + `Apfelbindung-4.0.1.pkg.sha256` (default
> arm64) and `Apfelbindung-4.0.1-universal.pkg` +
> `Apfelbindung-4.0.1-universal.pkg.sha256`. The previous release `v4.0.0` remains published
> at [github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0](https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0).
> The cask file in this repository has not been published to a tap or Homebrew Cask.
> Official Homebrew cask publication is blocked until a **signed and notarized** build
> exists, which is excluded by the user's current 4.0.1 scope decision. No credentials are
> stored in this repository.

## What the cask contains

- **Version:** `4.0.1` (matches `MARKETING_VERSION` in `Apfelbindung.xcodeproj`).
- **URL:** `https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.1/Apfelbindung-4.0.1.pkg`
  (the default **`arm64`-only** Apple Silicon package). The optional universal package
  `Apfelbindung-4.0.1-universal.pkg` (`x86_64` + `arm64`; published as a release asset and
  buildable with `BUILD_ARCHS=universal ./build-pkg.sh`) is separate and is not referenced by
  this cask.
- **SHA-256:** `b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`,
  matching the `Apfelbindung-4.0.1.pkg` release asset (**3,472,020 bytes**, 3.3 MB;
  `shasum -a 256 -c Apfelbindung-4.0.1.pkg.sha256` → `Apfelbindung-4.0.1.pkg: OK`) and
  `Apfelbindung-4.0.1.pkg.sha256`. The previous published 4.0.0 hash was
  `cbc540166101049bd5bcba9ca9ec17bc4dda96303ec1e134e94ae3e403941ab1` (the 4.0.0 package was
  3,470,908 bytes; `shasum -a 256 -c Apfelbindung-4.0.0.pkg.sha256` verified `OK`). If you
  rebuild the 4.0.1 package, recompute the checksum and update the cask before publishing:

  ```bash
  shasum -a 256 Apfelbindung-4.0.1.pkg
  ```

- **Minimum macOS:** Sonoma (macOS 14), via `depends_on macos: :sonoma`.
- **Installer:** the `.pkg` is installed with `pkg "Apfelbindung-#{version}.pkg"`. The built
  package metadata uses bundle/package identifier `com.apfelbindung.app`, matching
  `Installer/component.plist` (strict bundle identifier, `/Applications/Apfelbindung.app`) and
  `Installer/distribution.xml`. `uninstall` quits `com.apfelbindung.app` and removes the
  package receipt through `pkgutil`.
- **Uninstall and zap:** `brew uninstall --cask apfelbindung` quits the app and removes the
  package receipt (and the installed app). `brew uninstall --cask --zap apfelbindung` also
  removes local data listed in the `zap` stanza (`Application Support`, Caches, LaunchAgent,
  and preferences). The legacy `Installer/postinstall` and `Installer/scripts/postinstall`
  create the same Application Support/Caches directories and register the app with
  LaunchServices; the current `./build-pkg.sh` uses `productbuild --component` and therefore
  produces a component package with id `com.apfelbindung.app` and no embedded scripts.
- **Caveats:** the cask documents that the build is ad-hoc signed and not notarized and points
  to [Installing an unsigned build](unsigned-install.md).

## Local validation

The cask was validated locally against the final 4.0.1 arm64 package hash:
`ruby -c Casks/apfelbindung.rb` → `Syntax OK`; `brew style Casks/apfelbindung.rb` → no
offenses; the offline Homebrew auditor below → `AUDIT OK`; and the cask SHA-256 matches
`Apfelbindung-4.0.1.pkg.sha256` (`b66d112607531171a9c5c31b9c6b699a2055cb2df2780bd0bb60b1b9565c3641`).
No tap or Homebrew Cask submission was performed:

```bash
ruby -c Casks/apfelbindung.rb
brew style Casks/apfelbindung.rb
```

Homebrew 7 disables `brew audit` with a file path (`brew audit Casks/apfelbindung.rb` is
rejected); `brew audit --cask` expects a cask name in a tap. To run the same offline auditor
against the file without creating a tap or using the network:

```bash
HOMEBREW_NO_AUTO_UPDATE=1 brew ruby -e 'require "cask/cask_loader"; require "cask/auditor"; cask = Cask::CaskLoader.from_path("Casks/apfelbindung.rb"); errors = Cask::Auditor.audit(cask, audit_online: false, any_named_args: true); if errors.empty?; puts "AUDIT OK"; else; errors.each { |e| puts e.summary }; exit 1; end'
```

The online/new-cask audit (`brew audit --cask --new --online ...`) is not run; the published
`v4.0.1` arm64 release asset and checksum match the cask, but tap publication and Homebrew
Cask submission remain blocked on a signed/notarized release.

## Creating a tap and installing (manual, not run by this repository)

These steps are for a maintainer with a GitHub account and push access to the tap
repository. They create a separate public tap repository and push the cask file; this
repository does not do any of this automatically and stores no credentials. The published
`Apfelbindung-4.0.1.pkg` asset in the GitHub release must have bytes identical to the
checksum in the cask.

```bash
TAP_OWNER="rockmadehome"  # change to your GitHub username or organisation
brew tap-new --branch main "$TAP_OWNER/homebrew-tap"
TAP_DIR="$(brew --repository "$TAP_OWNER/tap")"
mkdir -p "$TAP_DIR/Casks"
cp Casks/apfelbindung.rb "$TAP_DIR/Casks/apfelbindung.rb"
git -C "$TAP_DIR" add Casks/apfelbindung.rb
git -C "$TAP_DIR" commit -m "Add Apfelbindung 4.0.1 cask"
git -C "$TAP_DIR" remote get-url origin >/dev/null 2>&1 || \
  git -C "$TAP_DIR" remote add origin "https://github.com/$TAP_OWNER/homebrew-tap.git"
git -C "$TAP_DIR" push -u origin main
brew audit --cask "$TAP_OWNER/tap/apfelbindung"
brew install --cask "$TAP_OWNER/tap/apfelbindung"
```

Create the empty public GitHub repository `<owner>/homebrew-tap` manually before pushing;
never commit tokens or credentials to the tap or this repository. Because the current build
is unsigned and not notarized, Gatekeeper will still warn on first launch even when installed
through Homebrew; follow [Installing an unsigned build](unsigned-install.md).

## Submitting to Homebrew Cask (manual, blocked until signed + notarized)

Official submission to `Homebrew/homebrew-cask` is **not** possible with the current
unsigned/ad-hoc build. When a Developer ID-signed and notarized release exists (a separate
product/release decision):

1. Publish the signed, notarized `.pkg` and `.pkg.sha256` on GitHub Releases (under a new
   version/tag if `v4.0.1` is already published unsigned).
2. Update `Casks/apfelbindung.rb` if the asset hash or URL changes, and run the online audit:
   `brew audit --cask --new --online <owner>/tap/apfelbindung`.
3. Fork `Homebrew/homebrew-cask` and submit `Casks/a/apfelbindung.rb` with a pull request that
   follows the Homebrew Cask contribution rules, or use `brew bump-cask-pr` from the tap after
   the cask has been published there.
4. Keep the app's `livecheck` stanza or the maintainers' replacement up to date so `brew
   livecheck` detects new releases.

Do not submit a cask pointing to an unsigned build or unpublished asset, and do not publish a
tap or release as part of this repository's build scripts.
