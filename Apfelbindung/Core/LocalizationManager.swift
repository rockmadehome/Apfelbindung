import Foundation
import Combine
import ObjectiveC

extension Notification.Name {
    /// Posted on the main thread when the effective language changes so AppKit
    /// surfaces (window titles, notification actions, custom alert labels) can
    /// refresh alongside SwiftUI views.
    static let localizationDidChange = Notification.Name("ApfelbindungLocalizationDidChange")
}

/// Thread-safe localization runtime used by the Bundle lookup swizzle. It resolves
/// strings from the selected language's compiled `.lproj` bundle and falls back
/// to English and finally to the provided value/key.
final class LocalizationRuntime: @unchecked Sendable {
    static let shared = LocalizationRuntime()

    private let lock = NSLock()
    private var language: AppLanguage = .en
    private var resourceBundle: Bundle = .main
    private var bundleCache: [String: Bundle] = [:]

    private static let swizzleLock = NSLock()
    private static var swizzleInstalled = false

    init() {}

    func configure(resourceBundle: Bundle, language: AppLanguage) {
        lock.lock()
        self.resourceBundle = resourceBundle
        self.language = language.isSystem ? AppLanguage.fallback : language
        self.bundleCache.removeAll()
        lock.unlock()
    }

    func setLanguage(_ language: AppLanguage) {
        let concrete = language.isSystem ? AppLanguage.fallback : language
        lock.lock()
        self.language = concrete
        lock.unlock()
    }

    func currentLanguage() -> AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return language
    }

    func localizedString(forKey key: String, value: String? = nil, table: String? = nil) -> String {
        lock.lock()
        let language = self.language
        let resourceBundle = self.resourceBundle
        lock.unlock()

        let missingSentinel = "\u{1F6F8}__APFELBINDUNG_MISSING__\u{1F6F8}"
        if let bundle = localizedBundle(for: language, in: resourceBundle) {
            let result = bundle.localizedString(forKey: key, value: missingSentinel, table: table)
            if result != missingSentinel {
                return result
            }
        }
        if language != AppLanguage.fallback,
           let bundle = localizedBundle(for: AppLanguage.fallback, in: resourceBundle) {
            let result = bundle.localizedString(forKey: key, value: missingSentinel, table: table)
            if result != missingSentinel {
                return result
            }
        }
        if let value, !value.isEmpty {
            return value
        }
        return key
    }

    private func localizedBundle(for language: AppLanguage, in resourceBundle: Bundle) -> Bundle? {
        guard !language.isSystem else { return nil }
        let identifier = language.rawValue
        lock.lock()
        if let cached = bundleCache[identifier] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var candidates: [String] = []
        if let path = resourceBundle.path(forResource: identifier, ofType: "lproj") {
            candidates.append(path)
        }
        if let resourceURL = resourceBundle.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("\(identifier).lproj").path)
        }
        candidates.append(resourceBundle.bundleURL.appendingPathComponent("\(identifier).lproj").path)

        var resolved: Bundle?
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if let bundle = Bundle(path: path) {
                resolved = bundle
                break
            }
        }
        guard let resolved else { return nil }
        lock.lock()
        bundleCache[identifier] = resolved
        lock.unlock()
        return resolved
    }

    // MARK: - Bundle lookup swizzle

    /// Installs lookup hooks on `Bundle` once so `String(localized:)`,
    /// `NSLocalizedString`, and SwiftUI `LocalizedStringKey` resolve through the
    /// selected language without relaunching. Only `Bundle.main` is intercepted;
    /// all other bundles pass through untouched.
    static func installSwizzleIfNeeded() {
        swizzleLock.lock()
        defer { swizzleLock.unlock() }
        guard !swizzleInstalled else { return }
        swizzleInstalled = true

        swizzleThreeArgumentLookup()
        swizzleLocalizationsLookup(
            selectorName: "localizedStringForKey:value:table:localizations:"
        )
        swizzleLocalizationsLookup(
            selectorName: "_localizedStringForKey:value:table:localizations:"
        )
        swizzleLocalizationLookup(
            selectorName: "localizedStringForKey:value:table:localization:"
        )
    }

    private static func swizzleThreeArgumentLookup() {
        let selector = #selector(Bundle.localizedString(forKey:value:table:))
        guard let method = class_getInstanceMethod(Bundle.self, selector) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, String, String?, String?) -> String
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject, String, String?, String?) -> String = { object, key, value, table in
            if object === Bundle.main {
                return LocalizationRuntime.shared.localizedString(forKey: key, value: value, table: table)
            }
            return original(object, selector, key, value, table)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func swizzleLocalizationsLookup(selectorName: String) {
        let selector = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(Bundle.self, selector) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, String, String?, String?, [String]?) -> String
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject, String, String?, String?, [String]?) -> String = { object, key, value, table, localizations in
            if object === Bundle.main {
                return LocalizationRuntime.shared.localizedString(forKey: key, value: value, table: table)
            }
            return original(object, selector, key, value, table, localizations)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func swizzleLocalizationLookup(selectorName: String) {
        let selector = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(Bundle.self, selector) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, String, String?, String?, String?) -> String
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject, String, String?, String?, String?) -> String = { object, key, value, table, localization in
            if object === Bundle.main {
                return LocalizationRuntime.shared.localizedString(forKey: key, value: value, table: table)
            }
            return original(object, selector, key, value, table, localization)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

/// Observable application language selection persisted in UserDefaults under
/// `appLanguage`. Changing the selection applies immediately through
/// `LocalizationRuntime` and posts `.localizationDidChange`.
@MainActor
final class LocalizationManager: ObservableObject {
    static let defaultsKey = "appLanguage"

    static let shared = LocalizationManager(
        defaults: .standard,
        preferredLanguagesProvider: { Locale.preferredLanguages },
        resourceBundle: .main,
        runtime: .shared,
        installsRuntime: true
    )

    @Published var selection: AppLanguage {
        didSet {
            guard selection != oldValue else { return }
            persistSelection()
            applySelection()
        }
    }

    @Published private(set) var effectiveLanguage: AppLanguage

    private let defaults: UserDefaults
    private let preferredLanguagesProvider: () -> [String]
    private let runtime: LocalizationRuntime
    private let resourceBundle: Bundle

    init(
        defaults: UserDefaults = .standard,
        preferredLanguagesProvider: @escaping () -> [String] = { Locale.preferredLanguages },
        resourceBundle: Bundle = .main,
        runtime: LocalizationRuntime? = nil,
        installsRuntime: Bool = false
    ) {
        self.defaults = defaults
        self.preferredLanguagesProvider = preferredLanguagesProvider
        self.resourceBundle = resourceBundle
        let runtime = runtime ?? LocalizationRuntime()
        self.runtime = runtime
        let stored = AppLanguage.normalizedSelection(defaults.string(forKey: Self.defaultsKey))
        self.selection = stored
        let effective = AppLanguage.effectiveLanguage(
            selection: stored,
            preferredLanguages: preferredLanguagesProvider()
        )
        self.effectiveLanguage = effective
        runtime.configure(resourceBundle: resourceBundle, language: effective)
        if installsRuntime {
            LocalizationRuntime.installSwizzleIfNeeded()
        }
    }

    var locale: Locale { effectiveLanguage.locale }

    var languageLabel: String { AppLanguage.languageLabel(in: effectiveLanguage) }

    var effectiveDisplayName: String { effectiveLanguage.displayName(in: effectiveLanguage) }

    func displayName(for language: AppLanguage) -> String {
        language.displayName(in: effectiveLanguage)
    }

    func localizedString(forKey key: String, table: String? = nil) -> String {
        runtime.localizedString(forKey: key, value: nil, table: table)
    }

    /// Recomputes the effective language (used when system preferences change
    /// while `.system` is selected).
    func refreshSystemResolution() {
        applySelection()
    }

    private func persistSelection() {
        defaults.set(selection.rawValue, forKey: Self.defaultsKey)
    }

    private func applySelection() {
        let newEffective = AppLanguage.effectiveLanguage(
            selection: selection,
            preferredLanguages: preferredLanguagesProvider()
        )
        runtime.setLanguage(newEffective)
        guard newEffective != effectiveLanguage else { return }
        effectiveLanguage = newEffective
        NotificationCenter.default.post(
            name: .localizationDidChange,
            object: self,
            userInfo: ["effectiveLanguage": newEffective.rawValue]
        )
    }
}
