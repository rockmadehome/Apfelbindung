import XCTest

final class LocalizationTests: XCTestCase {
    private func loadCatalog(_ name: String) throws -> [String: Any] {
        let root = testRepoRoot(filePath: #filePath)
        let url = root.appendingPathComponent("Apfelbindung/\(name)")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLocalizableCatalogCoversEnglishAndSpanish() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let sourceLanguage = catalog["sourceLanguage"] as? String
        XCTAssertEqual(sourceLanguage, "en")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        XCTAssertEqual(strings.count, 825, "Expected 825 localization keys in the catalog")

        var missing: [String] = []
        for (key, raw) in strings {
            guard let entry = raw as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any] else {
                missing.append("\(key): no localizations")
                continue
            }
            for language in ["en", "es"] {
                guard let translation = localizations[language] as? [String: Any],
                      let unit = translation["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String,
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    missing.append("\(key): missing \(language) translation")
                    continue
                }
                if let state = unit["state"] as? String {
                    XCTAssertEqual(state, "translated", "\(key) (\(language)) should be translated")
                }
            }
        }
        XCTAssertTrue(missing.isEmpty, "Localization gaps: \(missing.prefix(10).joined(separator: "; "))")
    }

    func testInfoPlistCatalogCoversContactsUsageDescription() throws {
        let catalog = try loadCatalog("InfoPlist.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let entry = try XCTUnwrap(strings["NSContactsUsageDescription"] as? [String: Any])
        let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
        for language in ["en", "es"] {
            let translation = try XCTUnwrap(localizations[language] as? [String: Any])
            let unit = try XCTUnwrap(translation["stringUnit"] as? [String: Any])
            let value = try XCTUnwrap(unit["value"] as? String)
            XCTAssertFalse(value.isEmpty)
            XCTAssertTrue(value.localizedCaseInsensitiveContains("contact"), "\(language) description should mention contacts")
        }
    }

    func testAssetCatalogIconExists() {
        let root = testRepoRoot(filePath: #filePath)
        let appIcon = root.appendingPathComponent("Apfelbindung/Resources/AppIcon.icns")
        XCTAssertTrue(FileManager.default.fileExists(atPath: appIcon.path))
        let iconSet = root.appendingPathComponent("Apfelbindung/Resources/Assets.xcassets/AppIcon.appiconset")
        XCTAssertTrue(FileManager.default.fileExists(atPath: iconSet.appendingPathComponent("Contents.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: iconSet.appendingPathComponent("icon_1024x1024.png").path))
        XCTAssertGreaterThan(
            (try? FileManager.default.attributesOfItem(atPath: appIcon.path)[.size] as? NSNumber)?.intValue ?? 0,
            0
        )
    }

    func testInfoPlistDoesNotDisableAppTransportSecurity() throws {
        let root = testRepoRoot(filePath: #filePath)
        let data = try Data(contentsOf: root.appendingPathComponent("Apfelbindung/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertNil(plist["NSAppTransportSecurity"], "ATS must not be disabled globally")
        XCTAssertNotNil(plist["NSContactsUsageDescription"])
    }
}
