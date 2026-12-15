# Homebrew cask

`Casks/apfelbindung.rb` is the Homebrew cask definition for **Apfelbindung 4.0.0**. It is kept
in this repository so the package metadata and checksum can be reviewed alongside the app.

> **Current publication status (2026-12-15): manual and blocked.** The cask file is validated
> locally only. No tap or external repository was created, nothing was pushed, and no release
> asset was published. Official Homebrew cask publication is blocked until a **signed and
> notarized** build exists, which is excluded by the user's current 4.0.0 scope decision.
> Publishing a release or tap still requires separate release approval. No credentials are
> stored in this repository.

## What the cask contains

- **Version:** `4.0.0` (matches `MARKETING_VERSION` in `Apfelbindung.xcodeproj`).
- **URL:** `https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg`
  (the default **`arm64`-only** Apple Silicon package). The optional manual universal build
  (`BUILD_ARCHS=universal ./build-pkg.sh` → `Apfelbindung-4.0.0-universal.pkg`) is a separate
  manual artifact and is not referenced by this cask.
- **SHA-256:** the checksum of the locally built default `Apfelbindung-4.0.0.pkg` (updated
  after the current arm64 rebuild on 2026-12-15 (permission-sync fix pass):
  `eb63143a93efb1966e89921d410467464940960cdc9906a21975f1b4d6a0e87d`, package size
  3,360,118 bytes; `shasum -a 256 -c Apfelbindung-4.0.0.pkg.sha256` verifies `OK`). If you
  rebuild the package, recompute the checksum and update the cask before publishing:

  ```bash
  shasum -a 256 Apfelbindung-4.0.0.pkg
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

These commands were run locally on macOS with Homebrew installed (re-validated after the current
arm64 rebuild and cask SHA-256 update: `Syntax OK`, `1 file inspected, no offenses detected`,
`AUDIT OK`; stored sha256 matches `Apfelbindung-4.0.0.pkg.sha256`) and did not publish
anything:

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

The online/new-cask audit (`brew audit --cask --new --online ...`) is not run because the
v4.0.0 release asset does not exist yet and publication is blocked.

## Creating a tap and installing (manual, not run by this repository)

These steps are for a maintainer with a GitHub account and release approval. They create a
separate public tap repository and push the cask file; this repository does not do any of
this automatically and stores no credentials. The v4.0.0 `.pkg` asset must be uploaded to the
GitHub release first, with identical bytes to the checksum in the cask.

```bash
TAP_OWNER="rockmadehome"  # change to your GitHub username or organisation
brew tap-new --branch main "$TAP_OWNER/homebrew-tap"
TAP_DIR="$(brew --repository "$TAP_OWNER/tap")"
mkdir -p "$TAP_DIR/Casks"
cp Casks/apfelbindung.rb "$TAP_DIR/Casks/apfelbindung.rb"
git -C "$TAP_DIR" add Casks/apfelbindung.rb
git -C "$TAP_DIR" commit -m "Add Apfelbindung 4.0.0 cask"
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

1. Publish the signed, notarized `.pkg` and `.pkg.sha256` on GitHub Releases with tag `v4.0.0`.
2. Update `Casks/apfelbindung.rb` if the asset hash or URL changes, and run the online audit:
   `brew audit --cask --new --online <owner>/tap/apfelbindung`.
3. Fork `Homebrew/homebrew-cask` and submit `Casks/a/apfelbindung.rb` with a pull request that
   follows the Homebrew Cask contribution rules, or use `brew bump-cask-pr` from the tap after
   the cask has been published there.
4. Keep the app's `livecheck` stanza or the maintainers' replacement up to date so `brew
   livecheck` detects new releases.

Do not submit a cask pointing to an unsigned build or unpublished asset, and do not publish a
tap or release as part of this repository's build scripts.
