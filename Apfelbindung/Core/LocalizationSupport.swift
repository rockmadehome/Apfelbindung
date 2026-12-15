import Foundation

/// User-selectable application language. `.system` follows the first supported
/// language in `Locale.preferredLanguages` and falls back deterministically to
/// English when none of the preferred languages is supported.
enum AppLanguage: String, CaseIterable, Equatable, Hashable {
    case system = "system"
    case es
    case en
    case fr
    case de
    case pt
    case it
    case ja
    case zhHans = "zh-Hans"

    static let fallback: AppLanguage = .en

    /// All concrete languages in the order shown in the picker (after System).
    static let concreteLanguages: [AppLanguage] = [
        .es, .en, .fr, .de, .pt, .it, .ja, .zhHans
    ]

    var isSystem: Bool { self == .system }

    /// BCP-47 identifier used for resources and locale-aware formatting.
    var localeIdentifier: String { rawValue }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Language subtag without region/script (e.g. `pt-BR` -> `pt`).
    static func languageCode(from identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let prefix = trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return prefix.lowercased()
    }

    /// Maps a language subtag to one of the eight supported concrete languages.
    static func language(forLanguageCode code: String) -> AppLanguage? {
        switch code.lowercased() {
        case "en": return .en
        case "es": return .es
        case "fr": return .fr
        case "de": return .de
        case "pt": return .pt
        case "it": return .it
        case "ja": return .ja
        case "zh": return .zhHans
        default: return nil
        }
    }

    /// Resolves the first supported language in a preferred-languages list.
    /// Unsupported entries are skipped; if nothing matches the fallback is English.
    static func resolvedSystemLanguage(preferredLanguages: [String]) -> AppLanguage {
        for identifier in preferredLanguages {
            let code = languageCode(from: identifier)
            if let language = language(forLanguageCode: code) {
                return language
            }
        }
        return .fallback
    }

    /// Explicit selection overrides system preferences; `.system` resolves through
    /// the preferred-languages chain.
    static func effectiveLanguage(
        selection: AppLanguage,
        preferredLanguages: [String]
    ) -> AppLanguage {
        if selection.isSystem {
            return resolvedSystemLanguage(preferredLanguages: preferredLanguages)
        }
        return selection
    }

    /// Validates a persisted raw value. Missing or unknown values default to `.system`.
    static func normalizedSelection(_ raw: String?) -> AppLanguage {
        guard let raw else { return .system }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .system }
        if trimmed.lowercased() == AppLanguage.system.rawValue { return .system }
        for language in AppLanguage.concreteLanguages where language.rawValue.lowercased() == trimmed.lowercased() {
            return language
        }
        return .system
    }

    /// Native name shown in the language picker. Concrete languages always use
    /// their own endonym (proper names are not translated); `.system` is labelled
    /// in the currently effective language.
    func displayName(in effective: AppLanguage) -> String {
        switch self {
        case .system: return AppLanguage.systemDisplayName(in: effective)
        case .es: return "Español"
        case .en: return "English"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .pt: return "Português"
        case .it: return "Italiano"
        case .ja: return "日本語"
        case .zhHans: return "简体中文"
        }
    }

    /// Localized label for the "System" picker option.
    static func systemDisplayName(in effective: AppLanguage) -> String {
        switch effective {
        case .system, .en, .de: return "System"
        case .es, .pt, .it: return "Sistema"
        case .fr: return "Système"
        case .ja: return "システム"
        case .zhHans: return "系统"
        }
    }

    /// Accessible label for the language picker.
    static func languageLabel(in effective: AppLanguage) -> String {
        switch effective {
        case .system, .en: return "Language"
        case .es, .pt: return "Idioma"
        case .fr: return "Langue"
        case .de: return "Sprache"
        case .it: return "Lingua"
        case .ja: return "言語"
        case .zhHans: return "语言"
        }
    }
}

/// Top-level categories in Settings/Preferences. Kept in Core so the mapping
/// and localized catalog keys can be asserted by logic and XCTest suites.
/// The UI renders a custom wrapping category bar (never a fixed-width TabView)
/// so all categories remain visible in every language and window size.
enum PreferencesCategory: String, CaseIterable, Identifiable, Equatable, Hashable {
    case general
    case devices
    case plugins
    case permissions
    case updates
    case privacy
    case about

    var id: String { rawValue }

    /// Catalog key for the visible category label.
    var titleKey: String {
        switch self {
        case .general: return "General"
        case .devices: return "Devices"
        case .plugins: return "Plugins"
        case .permissions: return "Permissions"
        case .updates: return "Updates"
        case .privacy: return "Privacy"
        case .about: return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .devices: return "iphone"
        case .plugins: return "puzzlepiece"
        case .permissions: return "hand.raised"
        case .updates: return "arrow.triangle.2.circlepath"
        case .privacy: return "lock.shield"
        case .about: return "info.circle"
        }
    }

    var accessibilityIdentifier: String { "preferences.category.\(rawValue)" }
}
