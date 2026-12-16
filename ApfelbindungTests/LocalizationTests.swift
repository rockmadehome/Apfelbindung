import XCTest

final class LocalizationTests: XCTestCase {
    private let allLanguages = ["en", "es", "fr", "de", "pt", "it", "ja", "zh-Hans"]
    private let sampleKeys = ["Devices", "Settings", "Connected", "Cancel", "Notifications", "Privacy", "Updates", "General"]

    private func loadCatalog(_ name: String) throws -> [String: Any] {
        let root = testRepoRoot(filePath: #filePath)
        let url = root.appendingPathComponent("Apfelbindung/\(name)")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func catalogValue(
        _ key: String,
        language: String,
        in strings: [String: Any]
    ) throws -> String {
        let entry = try XCTUnwrap(strings[key] as? [String: Any], "Missing key \(key)")
        let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
        let translation = try XCTUnwrap(localizations[language] as? [String: Any], "Missing \(language) for \(key)")
        let unit = try XCTUnwrap(translation["stringUnit"] as? [String: Any])
        return try XCTUnwrap(unit["value"] as? String)
    }

    /// Matches every printf/NSString format specifier used by the catalog,
    /// including positional arguments (`%1$@`), length modifiers (`%lld`),
    /// precision (`%.3f`) and literal percent (`%%`).
    private func formatSpecifiers(in value: String) -> [String] {
        let pattern = #"%(?:\d+\$)?[-+0#']?(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaAF%]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).compactMap {
            Range($0.range, in: value).map { String(value[$0]) }
        }.sorted()
    }

    private func escapeStringsEntry(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    /// Builds a temporary resource bundle with compiled-style plain `.strings`
    /// files for every catalog key in all 8 languages, plus a synthetic
    /// English-only key used to test the fallback chain.
    private func makeResourceBundle(strings: [String: Any]) throws -> Bundle {
        let directory = try makeTestTempDirectory("localization-bundle")
        let languages = ["en", "es", "fr", "de", "pt", "it", "ja", "zh-Hans"]
        for language in languages {
            let lproj = directory.appendingPathComponent("\(language).lproj", isDirectory: true)
            try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
            var contents = ""
            for key in strings.keys.sorted() {
                let value = try catalogValue(key, language: language, in: strings)
                contents += "\"\(escapeStringsEntry(key))\" = \"\(escapeStringsEntry(value))\";\n"
            }
            if language == "en" {
                contents += "\"__test_english_only__\" = \"English fallback\";\n"
            }
            try contents.write(
                to: lproj.appendingPathComponent("Localizable.strings"),
                atomically: true,
                encoding: .utf8
            )
        }
        return try XCTUnwrap(Bundle(path: directory.path))
    }

    // MARK: - Catalog coverage

    func testLocalizableCatalogCoversAllEightLanguages() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let sourceLanguage = catalog["sourceLanguage"] as? String
        XCTAssertEqual(sourceLanguage, "en")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        XCTAssertEqual(strings.count, 843, "Expected 843 localization keys in the catalog")

        var missing: [String] = []
        var extraLanguages: [String] = []
        var specifierMismatches: [String] = []
        let expectedLanguages = Set(allLanguages)

        for (key, raw) in strings {
            guard let entry = raw as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any] else {
                missing.append("\(key): no localizations")
                continue
            }
            let languages = Set(localizations.keys)
            if languages != expectedLanguages {
                extraLanguages.append("\(key): got \(languages.sorted()), expected \(allLanguages)")
            }
            let englishSpecifiers = formatSpecifiers(in: try catalogValue(key, language: "en", in: strings))
            for language in allLanguages {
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
                let specifiers = formatSpecifiers(in: value)
                if specifiers != englishSpecifiers {
                    specifierMismatches.append("\(key) (\(language)): \(specifiers) != \(englishSpecifiers)")
                }
            }
        }
        XCTAssertTrue(missing.isEmpty, "Localization gaps: \(missing.prefix(10).joined(separator: "; "))")
        XCTAssertTrue(extraLanguages.isEmpty, "Unexpected language sets: \(extraLanguages.prefix(5).joined(separator: "; "))")
        XCTAssertTrue(specifierMismatches.isEmpty, "Format specifier mismatches: \(specifierMismatches.prefix(10).joined(separator: "; "))")
    }

    func testUnsupportedFeatureAndMockCommandKeysCoverAllEightLanguages() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let keys = [
            "This feature is not supported by the KDE Connect client on the other machine.",
            "Not supported",
            "Mock phone request",
            "Simulates a Run Commands request from the paired phone using the same path as Android. Use it to test without a phone.",
            "Command",
            "Simulate request",
            "Safe sample",
            "Confirmation sample",
            "No commands configured yet. Create a sample command to simulate a phone request.",
            "Mock requests require a paired, connected device with Run Commands enabled.",
            "Simulated request sent.",
            "Sample echo",
            "Sample echo (confirmation)",
            "Could not add sample command.",
            "Copyright © %@ Eduardo Grendi Molina"
        ]
        for key in keys {
            for language in allLanguages {
                let value = try catalogValue(key, language: language, in: strings)
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(key) (\(language)) must not be empty"
                )
            }
        }
        XCTAssertEqual(
            try catalogValue(
                "This feature is not supported by the KDE Connect client on the other machine.",
                language: "es",
                in: strings
            ),
            "Esta función no es compatible con el cliente de KDE Connect de la otra máquina."
        )
        XCTAssertEqual(
            try catalogValue(
                "This feature is not supported by the KDE Connect client on the other machine.",
                language: "de",
                in: strings
            ),
            "Diese Funktion wird vom KDE Connect-Client auf dem anderen Gerät nicht unterstützt."
        )
        XCTAssertEqual(
            try catalogValue("Not supported", language: "es", in: strings),
            "No compatible"
        )
        XCTAssertEqual(
            try catalogValue("Mock phone request", language: "es", in: strings),
            "Simular petición del teléfono"
        )
        for language in allLanguages {
            XCTAssertEqual(
                try catalogValue("Copyright © %@ Eduardo Grendi Molina", language: language, in: strings),
                "Copyright © %@ Eduardo Grendi Molina"
            )
        }
    }

    func testFormatSpecifierParityIncludesPositionalPrecisionAndLiteralPercent() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let specialKeys = try strings.keys.filter { key in
            let specs = formatSpecifiers(in: try catalogValue(key, language: "en", in: strings))
            return specs.contains { $0 == "%1$@" || $0 == "%2$@" || $0 == "%lld" || $0 == "%.0f" || $0 == "%.3f" || $0 == "%%" || $0 == "%d" }
        }
        XCTAssertFalse(specialKeys.isEmpty)
        XCTAssertTrue(specialKeys.contains { $0.contains("%1$@") })
        XCTAssertTrue(specialKeys.contains { $0.contains("%lld") })
        for key in specialKeys {
            let expected = formatSpecifiers(in: try catalogValue(key, language: "en", in: strings))
            for language in allLanguages {
                let actual = formatSpecifiers(in: try catalogValue(key, language: language, in: strings))
                XCTAssertEqual(actual, expected, "\(key) (\(language)) format specifiers must match English")
            }
        }
    }

    func testInfoPlistCatalogCoversContactsUsageDescriptionInAllLanguages() throws {
        let catalog = try loadCatalog("InfoPlist.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let entry = try XCTUnwrap(strings["NSContactsUsageDescription"] as? [String: Any])
        let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
        XCTAssertEqual(Set(localizations.keys), Set(allLanguages))
        let keywords: [String: [String]] = [
            "en": ["contact"],
            "es": ["contact"],
            "fr": ["contact"],
            "de": ["kontakt"],
            "pt": ["contat"],
            "it": ["contatt"],
            "ja": ["連絡先"],
            "zh-Hans": ["通讯录", "联系人"]
        ]
        for language in allLanguages {
            let translation = try XCTUnwrap(localizations[language] as? [String: Any])
            let unit = try XCTUnwrap(translation["stringUnit"] as? [String: Any])
            let value = try XCTUnwrap(unit["value"] as? String)
            XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let state = unit["state"] as? String {
                XCTAssertEqual(state, "translated")
            }
            let lowercase = value.lowercased()
            let matches = (keywords[language] ?? []).contains { lowercase.contains($0.lowercased()) }
            XCTAssertTrue(matches, "\(language) description should mention contacts: \(value)")
        }
    }

    func testInfoPlistAndProjectDeclareAllEightLanguages() throws {
        let root = testRepoRoot(filePath: #filePath)
        let data = try Data(contentsOf: root.appendingPathComponent("Apfelbindung/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        let declared = try XCTUnwrap(plist["CFBundleLocalizations"] as? [String])
        XCTAssertEqual(Set(declared), Set(allLanguages))
        XCTAssertEqual(declared.count, allLanguages.count)

        let project = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        let regionBlock = try XCTUnwrap(
            project.range(of: "knownRegions = (").flatMap { start in
                project.range(of: ");", range: start.upperBound..<project.endIndex).map { start.lowerBound..<$0.upperBound }
            }
        )
        let knownRegions = String(project[regionBlock])
        for language in allLanguages {
            XCTAssertTrue(
                knownRegions.contains("\"\(language)\"") || knownRegions.contains("\n\t\t\t\t\(language),"),
                "knownRegions should include \(language)"
            )
        }
    }

    // MARK: - Language resolution

    func testSystemLanguageResolutionMapsLanguageCodesAndRegions() {
        let cases: [(String, AppLanguage)] = [
            ("es-ES", .es), ("es-MX", .es), ("es_419", .es),
            ("en-US", .en), ("en-GB", .en),
            ("fr-FR", .fr), ("fr-CA", .fr),
            ("de-DE", .de), ("de-AT", .de),
            ("pt-BR", .pt), ("pt-PT", .pt),
            ("it-IT", .it),
            ("ja-JP", .ja),
            ("zh-Hans-CN", .zhHans), ("zh-Hans", .zhHans),
            ("zh-Hant-TW", .zhHans), ("zh_CN", .zhHans),
            ("PT-br", .pt)
        ]
        for (identifier, expected) in cases {
            XCTAssertEqual(
                AppLanguage.resolvedSystemLanguage(preferredLanguages: [identifier]),
                expected,
                "\(identifier) should resolve to \(expected.rawValue)"
            )
        }
    }

    func testSystemResolutionPrefersFirstSupportedLanguageAndFallsBackToEnglish() {
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(preferredLanguages: []), .en)
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(preferredLanguages: ["ru-RU", "uk-UA"]), .en)
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(preferredLanguages: ["ru-RU", "es-ES", "en-US"]), .es)
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(preferredLanguages: ["nl-NL", "fr-CA", "de-DE"]), .fr)
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(preferredLanguages: ["", "  ", "ja-JP"]), .ja)
    }

    func testExplicitSelectionOverridesSystemAndDefaultIsSystem() {
        XCTAssertEqual(
            AppLanguage.effectiveLanguage(selection: .system, preferredLanguages: ["es-MX"]),
            .es
        )
        XCTAssertEqual(
            AppLanguage.effectiveLanguage(selection: .ja, preferredLanguages: ["es-MX"]),
            .ja
        )
        XCTAssertEqual(
            AppLanguage.effectiveLanguage(selection: .system, preferredLanguages: ["ru-RU"]),
            .en
        )
        XCTAssertEqual(AppLanguage.normalizedSelection(nil), .system)
        XCTAssertEqual(AppLanguage.normalizedSelection(""), .system)
        XCTAssertEqual(AppLanguage.normalizedSelection("unknown"), .system)
        XCTAssertEqual(AppLanguage.normalizedSelection("system"), .system)
        XCTAssertEqual(AppLanguage.normalizedSelection("FR"), .fr)
        XCTAssertEqual(AppLanguage.normalizedSelection("zh-hans"), .zhHans)
        XCTAssertEqual(AppLanguage.allCases.count, 9)
        XCTAssertEqual(AppLanguage.allCases.first, .system)
        XCTAssertEqual(
            AppLanguage.concreteLanguages.map { $0.displayName(in: .en) },
            ["Español", "English", "Français", "Deutsch", "Português", "Italiano", "日本語", "简体中文"]
        )
        for language in AppLanguage.concreteLanguages {
            XCTAssertFalse(AppLanguage.systemDisplayName(in: language).isEmpty)
            XCTAssertFalse(AppLanguage.languageLabel(in: language).isEmpty)
        }
        XCTAssertEqual(AppLanguage.systemDisplayName(in: .es), "Sistema")
        XCTAssertEqual(AppLanguage.languageLabel(in: .es), "Idioma")
        XCTAssertEqual(AppLanguage.systemDisplayName(in: .fr), "Système")
        XCTAssertEqual(AppLanguage.systemDisplayName(in: .ja), "システム")
        XCTAssertEqual(AppLanguage.systemDisplayName(in: .zhHans), "系统")
    }

    // MARK: - Runtime lookup and fallback chain

    func testTranslationLookupReturnsExpectedSamplesInAllEightLanguages() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let bundle = try makeResourceBundle(strings: strings)
        let runtime = LocalizationRuntime()
        runtime.configure(resourceBundle: bundle, language: .en)

        for language in AppLanguage.concreteLanguages {
            runtime.setLanguage(language)
            for key in sampleKeys {
                let expected = try catalogValue(key, language: language.rawValue, in: strings)
                XCTAssertEqual(
                    runtime.localizedString(forKey: key, value: nil, table: nil),
                    expected,
                    "\(language.rawValue) lookup for \(key)"
                )
            }
        }
    }

    @MainActor
    func testFullCatalogResolvesThroughRuntimeForEveryLanguage() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let bundle = try makeResourceBundle(strings: strings)
        let suiteName = "LocalizationRuntime-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let runtime = LocalizationRuntime()
        let manager = LocalizationManager(
            defaults: defaults,
            preferredLanguagesProvider: { ["en-US"] },
            resourceBundle: bundle,
            runtime: runtime,
            installsRuntime: false
        )
        var mismatches: [String] = []
        for language in AppLanguage.concreteLanguages {
            manager.selection = language
            for key in strings.keys {
                let expected = try catalogValue(key, language: language.rawValue, in: strings)
                let actual = manager.localizedString(forKey: key)
                if actual != expected {
                    mismatches.append("\(language.rawValue)/\(key): \(actual) != \(expected)")
                }
            }
        }
        XCTAssertTrue(mismatches.isEmpty, "Runtime lookup mismatches: \(mismatches.prefix(5).joined(separator: "; "))")
    }

    func testFallbackChainSelectedThenEnglishThenKeyOrValue() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let bundle = try makeResourceBundle(strings: strings)
        let runtime = LocalizationRuntime()
        runtime.configure(resourceBundle: bundle, language: .en)

        // Selected language has the key.
        runtime.setLanguage(.fr)
        XCTAssertEqual(
            runtime.localizedString(forKey: "Devices"),
            try catalogValue("Devices", language: "fr", in: strings)
        )

        // Missing in selected language -> English fallback.
        XCTAssertEqual(runtime.localizedString(forKey: "__test_english_only__"), "English fallback")

        // Missing everywhere -> key, or explicit value when supplied.
        XCTAssertEqual(runtime.localizedString(forKey: "__missing_everywhere__"), "__missing_everywhere__")
        XCTAssertEqual(
            runtime.localizedString(forKey: "__missing_everywhere__", value: "Fallback Value"),
            "Fallback Value"
        )

        // Missing selected lproj entirely -> English fallback.
        let onlyEnglish = try makeTestTempDirectory("localization-en-only")
        let enLproj = onlyEnglish.appendingPathComponent("en.lproj", isDirectory: true)
        try FileManager.default.createDirectory(at: enLproj, withIntermediateDirectories: true)
        try "\"Only English\" = \"Only English\";\n".write(
            to: enLproj.appendingPathComponent("Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        runtime.configure(resourceBundle: try XCTUnwrap(Bundle(path: onlyEnglish.path)), language: .ja)
        XCTAssertEqual(runtime.localizedString(forKey: "Only English"), "Only English")
    }

    // MARK: - Manager state, persistence and notifications

    @MainActor
    func testLanguageManagerSwitchingPersistsPostsNotificationAndReloads() throws {
        let suiteName = "LocalizationManagerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let runtime = LocalizationRuntime()
        let manager = LocalizationManager(
            defaults: defaults,
            preferredLanguagesProvider: { ["es-MX"] },
            resourceBundle: .main,
            runtime: runtime,
            installsRuntime: false
        )
        XCTAssertEqual(manager.selection, .system)
        XCTAssertEqual(manager.effectiveLanguage, .es)
        XCTAssertNil(defaults.string(forKey: LocalizationManager.defaultsKey))

        let notification = expectation(description: "localizationDidChange posted on effective language change")
        var observedLanguage: String?
        var didFulfill = false
        let token = NotificationCenter.default.addObserver(
            forName: .localizationDidChange,
            object: manager,
            queue: nil
        ) { note in
            guard !didFulfill else { return }
            didFulfill = true
            observedLanguage = note.userInfo?["effectiveLanguage"] as? String
            notification.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        manager.selection = .fr
        wait(for: [notification], timeout: 1)
        XCTAssertEqual(observedLanguage, "fr")
        XCTAssertEqual(manager.effectiveLanguage, .fr)
        XCTAssertEqual(defaults.string(forKey: LocalizationManager.defaultsKey), "fr")
        XCTAssertEqual(runtime.currentLanguage(), .fr)

        let reloaded = LocalizationManager(
            defaults: defaults,
            preferredLanguagesProvider: { ["es-MX"] },
            resourceBundle: .main,
            runtime: LocalizationRuntime(),
            installsRuntime: false
        )
        XCTAssertEqual(reloaded.selection, .fr, "Explicit selection persists across launches")
        XCTAssertEqual(reloaded.effectiveLanguage, .fr)

        manager.selection = .system
        XCTAssertEqual(manager.effectiveLanguage, .es, "System selection follows preferred language")
        XCTAssertEqual(defaults.string(forKey: LocalizationManager.defaultsKey), "system")

        // Explicit selection switching away from the system language again.
        manager.selection = .zhHans
        XCTAssertEqual(manager.effectiveLanguage, .zhHans)
        XCTAssertEqual(defaults.string(forKey: LocalizationManager.defaultsKey), "zh-Hans")
    }

    @MainActor
    func testLanguageManagerUnsupportedSystemLanguageFallsBackToEnglish() throws {
        let suiteName = "LocalizationManagerFallback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = LocalizationManager(
            defaults: defaults,
            preferredLanguagesProvider: { ["ru-RU", "uk-UA"] },
            resourceBundle: .main,
            runtime: LocalizationRuntime(),
            installsRuntime: false
        )
        XCTAssertEqual(manager.selection, .system)
        XCTAssertEqual(manager.effectiveLanguage, .en)
        manager.selection = .de
        XCTAssertEqual(manager.effectiveLanguage, .de)
        manager.selection = .system
        XCTAssertEqual(manager.effectiveLanguage, .en)
    }

    // MARK: - Dynamic Bundle swizzle and dynamic constants

    @MainActor
    func testSwizzledLookupReturnsSelectedLanguageDynamically() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let bundle = try makeResourceBundle(strings: strings)
        let runtime = LocalizationRuntime.shared
        defer { runtime.configure(resourceBundle: .main, language: .en) }
        LocalizationRuntime.installSwizzleIfNeeded()
        runtime.configure(resourceBundle: bundle, language: .en)

        XCTAssertEqual(
            String(localized: "Devices"),
            try catalogValue("Devices", language: "en", in: strings)
        )

        runtime.setLanguage(.fr)
        let french = try catalogValue("Devices", language: "fr", in: strings)
        XCTAssertEqual(String(localized: "Devices"), french)
        XCTAssertEqual(NSLocalizedString("Devices", comment: ""), french)
        XCTAssertEqual(Bundle.main.localizedString(forKey: "Devices", value: nil, table: nil), french)

        runtime.setLanguage(.ja)
        let japanese = try catalogValue("Devices", language: "ja", in: strings)
        XCTAssertEqual(String(localized: "Devices"), japanese)
        XCTAssertNotEqual(japanese, french)

        runtime.setLanguage(.de)
        XCTAssertEqual(String(localized: "__test_english_only__"), "English fallback")

        // Manifest constants resolve dynamically rather than freezing at launch.
        runtime.setLanguage(.fr)
        let frenchManifest = try XCTUnwrap(
            PluginManifests.all.first(where: { $0.id == "share" })?.displayName
        )
        runtime.setLanguage(.de)
        let germanManifest = try XCTUnwrap(
            PluginRegistry.shared.manifests.first(where: { $0.id == "share" })?.displayName
        )
        XCTAssertEqual(frenchManifest, try catalogValue("File Transfer", language: "fr", in: strings))
        XCTAssertEqual(germanManifest, try catalogValue("File Transfer", language: "de", in: strings))
    }

    // MARK: - Preferences category bar

    func testPreferencesCategoryLabelsResolveInAllLanguagesAndUseCustomBar() throws {
        let catalog = try loadCatalog("Localizable.xcstrings")
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        let categories = PreferencesCategory.allCases
        XCTAssertEqual(categories.count, 7)
        XCTAssertEqual(categories.map(\.rawValue), ["general", "devices", "plugins", "permissions", "updates", "privacy", "about"])

        for language in allLanguages {
            var labels: [String] = []
            for category in categories {
                let label = try catalogValue(category.titleKey, language: language, in: strings)
                XCTAssertFalse(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                labels.append(label)
            }
            XCTAssertEqual(Set(labels).count, categories.count, "\(language) category labels should be unique")
        }

        let root = testRepoRoot(filePath: #filePath)
        let source = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/PreferencesView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(source.contains("TabView {"), "Preferences must use the custom wrapping category bar, not TabView")
        XCTAssertFalse(source.contains(".tabItem"), "Preferences must not use fixed tab items")
        XCTAssertTrue(source.contains("PreferencesCategory.allCases"))
        XCTAssertTrue(source.contains("PreferencesFlowLayout"))
        XCTAssertTrue(source.contains("accessibilityAddTraits"))
        XCTAssertTrue(source.contains("selectedCategory"))
    }

    // MARK: - Existing branding/plist checks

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
