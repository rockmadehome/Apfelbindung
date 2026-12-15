cask "apfelbindung" do
  version "4.0.0"
  sha256 "c592f0c04c0ec65ad92002f96075d22f4920da7d7adc469b2a6aec04ad1431b0"

  url "https://github.com/rockmadehome/Apfelbindung/releases/download/v#{version}/Apfelbindung-#{version}.pkg"
  name "Apfelbindung"
  desc "Native KDE Connect client"
  homepage "https://github.com/rockmadehome/Apfelbindung"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  pkg "Apfelbindung-#{version}.pkg"

  uninstall quit:    "com.apfelbindung.app",
            pkgutil: "com.apfelbindung.app"

  zap trash: [
    "~/Library/Application Support/Apfelbindung",
    "~/Library/Caches/Apfelbindung",
    "~/Library/LaunchAgents/com.apfelbindung.app.plist",
    "~/Library/Preferences/com.apfelbindung.app.plist",
  ]

  caveats <<~EOS
    Apfelbindung ships as an ad-hoc signed, non-notarized package. macOS
    Gatekeeper will warn on first install and first launch. Verify the
    checksum and follow the unsigned-install steps:
      https://github.com/rockmadehome/Apfelbindung/blob/main/docs/unsigned-install.md
  EOS
end
