import Foundation
import Combine
import CryptoKit
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Constants and URL policy

enum UpdateCheckerConstants {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/rockmadehome/Apfelbindung/releases/latest")!
    static let apiTimeout: TimeInterval = 15
    static let downloadRequestTimeout: TimeInterval = 30
    static let downloadResourceTimeout: TimeInterval = 60 * 60
    static let maxReleaseJSONBytes = 1_048_576
    static let maxChecksumBytes = 16_384
    static let maxPackageBytes: Int64 = 1_024 * 1_024 * 1_024
    static let userAgentProduct = "Apfelbindung"
}

enum UpdateURLPolicy {
    static let githubHost = "github.com"
    static let apiHost = "api.github.com"
    static let releaseAssetHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]
    static let repositoryPathPrefix = "/rockmadehome/Apfelbindung/"
    static let apiRepositoryPathPrefix = "/repos/rockmadehome/Apfelbindung/"

    /// Only HTTPS URLs without embedded credentials on the default port are requested.
    static func isSecureHTTPS(_ url: URL?) -> Bool {
        guard let url,
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        if let port = url.port, port != 443 { return false }
        if let user = url.user, !user.isEmpty { return false }
        if let password = url.password, !password.isEmpty { return false }
        return true
    }

    /// Expected GitHub release hosts only, with the repository path enforced on
    /// github.com / api.github.com so an arbitrary HTTPS host or repo is rejected.
    static func isTrustedGitHubURL(_ url: URL?) -> Bool {
        guard let url, isSecureHTTPS(url), let host = url.host?.lowercased() else { return false }
        guard releaseAssetHosts.contains(host) else { return false }
        switch host {
        case githubHost:
            return url.path.hasPrefix(repositoryPathPrefix)
        case apiHost:
            return url.path.hasPrefix(apiRepositoryPathPrefix)
        default:
            return true
        }
    }

    /// Package/checksum downloads must be GitHub release assets (or the
    /// documented GitHub redirect targets), never an arbitrary HTTPS host.
    static func isTrustedAssetURL(_ url: URL?) -> Bool {
        guard let url, isTrustedGitHubURL(url), let host = url.host?.lowercased() else { return false }
        switch host {
        case githubHost:
            return url.path.hasPrefix(repositoryPathPrefix + "releases/download/")
        case apiHost:
            return url.path.hasPrefix(apiRepositoryPathPrefix)
        default:
            return true
        }
    }

    static func allowsRedirect(to request: URLRequest) -> Bool {
        isTrustedAssetURL(request.url)
    }
}

/// Shared maximum-size decision for download delegates and post-download checks.
enum UpdateDownloadLimitPolicy {
    static func exceedsLimit(
        written: Int64,
        expected: Int64 = 0,
        contentLength: Int64 = 0,
        maxBytes: Int64
    ) -> Bool {
        guard maxBytes > 0 else { return true }
        if written > maxBytes { return true }
        if expected > 0 && expected > maxBytes { return true }
        if contentLength > 0 && contentLength > maxBytes { return true }
        return false
    }
}

// MARK: - Semantic version

struct SemanticVersion: Equatable, Comparable, Hashable, CustomStringConvertible {
    enum PrereleaseIdentifier: Equatable, Hashable {
        case numeric(String)
        case alphanumeric(String)

        var text: String {
            switch self {
            case .numeric(let value), .alphanumeric(let value): return value
            }
        }
    }

    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [PrereleaseIdentifier]

    init(major: Int, minor: Int, patch: Int, prerelease: [PrereleaseIdentifier] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// Parses SemVer 2.0.0 with an optional leading `v`/`V`. Build metadata is
    /// accepted and validated but ignored for precedence and equality.
    static func parse(_ raw: String) -> SemanticVersion? {
        guard !raw.isEmpty,
              raw == raw.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        var text = raw
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }

        let buildParts = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if buildParts.count == 2 {
            guard isValidIdentifiers(String(buildParts[1])) else { return nil }
            text = String(buildParts[0])
        }

        var prerelease: [PrereleaseIdentifier] = []
        let dashParts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        if dashParts.count == 2 {
            let pre = String(dashParts[1])
            guard !pre.isEmpty else { return nil }
            let identifiers = pre.split(separator: ".", omittingEmptySubsequences: false)
            for identifier in identifiers {
                guard !identifier.isEmpty,
                      identifier.allSatisfy({ isAllowedIdentifierCharacter($0) }) else {
                    return nil
                }
                if identifier.allSatisfy({ $0.isNumber }) {
                    guard !(identifier.count > 1 && identifier.first == "0") else { return nil }
                    prerelease.append(.numeric(String(identifier)))
                } else {
                    prerelease.append(.alphanumeric(String(identifier)))
                }
            }
            text = String(dashParts[0])
        }

        let coreParts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard coreParts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in coreParts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isNumber }),
                  !(part.count > 1 && part.first == "0"),
                  let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }
        return SemanticVersion(
            major: numbers[0],
            minor: numbers[1],
            patch: numbers[2],
            prerelease: prerelease
        )
    }

    private static func isValidIdentifiers(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        for identifier in value.split(separator: ".", omittingEmptySubsequences: false) {
            guard !identifier.isEmpty,
                  identifier.allSatisfy({ isAllowedIdentifierCharacter($0) }) else {
                return false
            }
        }
        return true
    }

    private static func isAllowedIdentifierCharacter(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return false
        }
        return scalar.isASCII
            && (character.isLetter || character.isNumber || character == "-")
    }

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        guard !prerelease.isEmpty else { return core }
        return core + "-" + prerelease.map(\.text).joined(separator: ".")
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        return comparePrerelease(lhs.prerelease, rhs.prerelease) == .orderedAscending
    }

    private static func comparePrerelease(
        _ lhs: [PrereleaseIdentifier],
        _ rhs: [PrereleaseIdentifier]
    ) -> ComparisonResult {
        if lhs.isEmpty && rhs.isEmpty { return .orderedSame }
        if lhs.isEmpty { return .orderedDescending }
        if rhs.isEmpty { return .orderedAscending }

        let count = min(lhs.count, rhs.count)
        for index in 0..<count {
            let result = compareIdentifier(lhs[index], rhs[index])
            if result != .orderedSame { return result }
        }
        if lhs.count == rhs.count { return .orderedSame }
        return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
    }

    private static func compareIdentifier(
        _ lhs: PrereleaseIdentifier,
        _ rhs: PrereleaseIdentifier
    ) -> ComparisonResult {
        switch (lhs, rhs) {
        case (.numeric(let left), .numeric(let right)):
            if left.count != right.count {
                return left.count < right.count ? .orderedAscending : .orderedDescending
            }
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        case (.numeric, .alphanumeric):
            return .orderedAscending
        case (.alphanumeric, .numeric):
            return .orderedDescending
        case (.alphanumeric(let left), .alphanumeric(let right)):
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        }
    }
}

// MARK: - Release parsing and asset selection

struct GitHubReleaseAsset: Equatable {
    let name: String
    let downloadURL: URL
    let size: Int64
    let contentType: String?
}

struct GitHubRelease: Equatable {
    let tagName: String
    let version: SemanticVersion
    let htmlURL: URL
    let body: String
    let publishedAt: Date?
    let assets: [GitHubReleaseAsset]
}

enum UpdateParseError: Error, Equatable {
    case emptyResponse
    case malformedJSON
    case missingTag
    case invalidVersion
    case invalidHTMLURL
    case untrustedHTMLURL
    case invalidAssetURL
    case untrustedAssetURL
    case responseTooLarge
}

enum GitHubReleaseParser {
    private struct RawRelease: Decodable {
        let tagName: String?
        let htmlURL: String?
        let body: String?
        let publishedAt: String?
        let assets: [RawAsset]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case publishedAt = "published_at"
            case assets
        }
    }

    private struct RawAsset: Decodable {
        let name: String?
        let browserDownloadURL: String?
        let size: Int64?
        let contentType: String?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
            case contentType = "content_type"
        }
    }

    static func parse(_ data: Data) -> Result<GitHubRelease, UpdateParseError> {
        guard !data.isEmpty else { return .failure(.emptyResponse) }
        guard data.count <= UpdateCheckerConstants.maxReleaseJSONBytes else {
            return .failure(.responseTooLarge)
        }

        let raw: RawRelease
        do {
            raw = try JSONDecoder().decode(RawRelease.self, from: data)
        } catch {
            return .failure(.malformedJSON)
        }

        guard let rawTag = raw.tagName else { return .failure(.missingTag) }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return .failure(.missingTag) }
        guard let version = SemanticVersion.parse(tag) else { return .failure(.invalidVersion) }

        guard let htmlString = raw.htmlURL,
              let htmlURL = URL(string: htmlString),
              UpdateURLPolicy.isSecureHTTPS(htmlURL) else {
            return .failure(.invalidHTMLURL)
        }
        guard UpdateURLPolicy.isTrustedGitHubURL(htmlURL) else {
            return .failure(.untrustedHTMLURL)
        }

        var assets: [GitHubReleaseAsset] = []
        for rawAsset in raw.assets ?? [] {
            guard let name = rawAsset.name, !name.isEmpty else {
                return .failure(.malformedJSON)
            }
            guard let urlString = rawAsset.browserDownloadURL,
                  let url = URL(string: urlString),
                  UpdateURLPolicy.isSecureHTTPS(url) else {
                return .failure(.invalidAssetURL)
            }
            guard UpdateURLPolicy.isTrustedAssetURL(url) else {
                return .failure(.untrustedAssetURL)
            }
            assets.append(
                GitHubReleaseAsset(
                    name: name,
                    downloadURL: url,
                    size: max(0, rawAsset.size ?? 0),
                    contentType: rawAsset.contentType
                )
            )
        }

        return .success(
            GitHubRelease(
                tagName: tag,
                version: version,
                htmlURL: htmlURL,
                body: raw.body ?? "",
                publishedAt: parseDate(raw.publishedAt),
                assets: assets
            )
        )
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw)
    }
}

struct UpdateAssetSelection: Equatable {
    let package: GitHubReleaseAsset?
    let checksum: GitHubReleaseAsset?

    static let empty = UpdateAssetSelection(package: nil, checksum: nil)
}

enum UpdateAssetSelector {
    static func select(
        assets: [GitHubReleaseAsset],
        version: SemanticVersion
    ) -> UpdateAssetSelection {
        let validAssets = assets.filter { UpdateURLPolicy.isTrustedAssetURL($0.downloadURL) }
        let packages = validAssets.filter { $0.name.lowercased().hasSuffix(".pkg") }
        guard !packages.isEmpty else { return .empty }

        let versionText = version.description.lowercased()
        let canonicalNames = [
            "apfelbindung-\(versionText).pkg",
            "apfelbindung-\(versionText)-universal.pkg"
        ]
        let sortedPackages = packages.sorted { lhs, rhs in
            let left = lhs.name.lowercased()
            let right = rhs.name.lowercased()
            let leftRank = canonicalNames.firstIndex(of: left) ?? Int.max
            let rightRank = canonicalNames.firstIndex(of: right) ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            let leftHasVersion = left.contains(versionText)
            let rightHasVersion = right.contains(versionText)
            if leftHasVersion != rightHasVersion { return leftHasVersion }
            return left < right
        }
        let package = sortedPackages[0]

        let checksumCandidates = validAssets.filter { $0.name.lowercased().hasSuffix(".sha256") }
        let packageLower = package.name.lowercased()
        let exactChecksumName = packageLower + ".sha256"
        let baseChecksumName: String
        if packageLower.hasSuffix(".pkg") {
            baseChecksumName = String(packageLower.dropLast(4)) + ".sha256"
        } else {
            baseChecksumName = packageLower + ".sha256"
        }

        let sortedChecksums = checksumCandidates.sorted { $0.name.lowercased() < $1.name.lowercased() }
        let checksum = sortedChecksums.first(where: { $0.name.lowercased() == exactChecksumName })
            ?? sortedChecksums.first(where: { $0.name.lowercased() == baseChecksumName })

        return UpdateAssetSelection(package: package, checksum: checksum)
    }
}

// MARK: - Decision models

struct UpdateInfo: Equatable {
    let version: SemanticVersion
    let tagName: String
    let htmlURL: URL
    let body: String
    let publishedAt: Date?
    let packageAsset: GitHubReleaseAsset?
    let checksumAsset: GitHubReleaseAsset?

    var packageAvailable: Bool { packageAsset != nil }
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case updateAvailable(UpdateInfo)
    case failed(message: String)
}

struct UpdateDownloadProgress: Equatable {
    let receivedBytes: Int64
    let expectedBytes: Int64

    init(receivedBytes: Int64, expectedBytes: Int64) {
        self.receivedBytes = max(0, receivedBytes)
        self.expectedBytes = max(0, expectedBytes)
    }

    var fractionCompleted: Double {
        guard expectedBytes > 0 else { return 0 }
        return min(1, max(0, Double(receivedBytes) / Double(expectedBytes)))
    }

    var isIndeterminate: Bool { expectedBytes <= 0 }

    static func normalized(received: Int64, expected: Int64) -> UpdateDownloadProgress {
        UpdateDownloadProgress(receivedBytes: received, expectedBytes: expected)
    }
}

struct UpdateDownloadResult: Equatable {
    let fileURL: URL
    let packageName: String
    let verified: Bool
    let sha256: String?
}

enum UpdateDownloadState: Equatable {
    case idle
    case downloading(UpdateDownloadProgress)
    case downloaded(UpdateDownloadResult)
    case failed(message: String)
    case cancelled
}

enum UpdateVersionEvaluator {
    static func evaluate(release: GitHubRelease, currentVersion: SemanticVersion) -> UpdateState {
        guard release.version > currentVersion else { return .upToDate }
        let selection = UpdateAssetSelector.select(assets: release.assets, version: release.version)
        let info = UpdateInfo(
            version: release.version,
            tagName: release.tagName,
            htmlURL: release.htmlURL,
            body: release.body,
            publishedAt: release.publishedAt,
            packageAsset: selection.package,
            checksumAsset: selection.checksum
        )
        return .updateAvailable(info)
    }
}

// MARK: - Messages and error mapping

enum UpdateMessages {
    static let networkUnavailable = String(localized: "No network connection is available. Check your connection and try again.")
    static let timeout = String(localized: "The update request timed out. Please try again.")
    static let rateLimited = String(localized: "GitHub's update rate limit was reached. Please try again later.")
    static let notFound = String(localized: "No published release was found on GitHub.")
    static let unexpectedHTTP = String(localized: "GitHub returned an unexpected response")
    static let invalidResponse = String(localized: "The update information from GitHub was invalid.")
    static let invalidVersion = String(localized: "The latest release version could not be read.")
    static let invalidURL = String(localized: "The update download link is not a valid HTTPS URL.")
    static let untrustedURL = String(localized: "The update link points to an untrusted server and was blocked.")
    static let currentVersionUnknown = String(localized: "The current app version could not be determined.")
    static let missingPackage = String(localized: "The latest release does not include a macOS .pkg installer.")
    static let invalidPackageName = String(localized: "The update package name is invalid.")
    static let packageTooLarge = String(localized: "The update package is larger than the supported limit.")
    static let checksumRequired = String(localized: "This release does not publish a SHA-256 checksum for the installer, so the update was not downloaded.")
    static let checksumMalformed = String(localized: "The release checksum file is invalid.")
    static let checksumMismatch = String(localized: "The downloaded update failed SHA-256 verification and was removed.")
    static let downloadFailed = String(localized: "The update could not be downloaded. Please try again.")
    static let cancelled = String(localized: "The update download was cancelled.")
    static let insecureRedirect = String(localized: "The update download was blocked because it redirected to an insecure URL.")
    static let untrustedRedirect = String(localized: "The update download was blocked because it redirected to an untrusted server.")
    static let responseTooLarge = String(localized: "The update response was larger than expected.")
}

enum UpdateTransportError: Error, Equatable {
    case insecureURL
    case untrustedURL
    case insecureRedirect
    case untrustedRedirect
    case responseTooLarge
    case packageTooLarge
    case notHTTP
}

struct UpdateDownloadFailure: Error, Equatable {
    let message: String
}

enum UpdateErrorMapper {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    static func message(forStatusCode statusCode: Int, headers: [String: String] = [:]) -> String {
        switch statusCode {
        case 429:
            return UpdateMessages.rateLimited
        case 403:
            let remaining = headerValue("x-ratelimit-remaining", in: headers)
            let retryAfter = headerValue("retry-after", in: headers)
            if remaining == "0" || retryAfter != nil {
                return UpdateMessages.rateLimited
            }
            return String(format: String(localized: "GitHub returned an unexpected response (HTTP %@)."), String(statusCode))
        case 404:
            return UpdateMessages.notFound
        case 500...599:
            return String(format: String(localized: "GitHub is temporarily unavailable (HTTP %@). Please try again later."), String(statusCode))
        default:
            return String(format: String(localized: "GitHub returned an unexpected response (HTTP %@)."), String(statusCode))
        }
    }

    static func message(for parseError: UpdateParseError) -> String {
        switch parseError {
        case .emptyResponse, .malformedJSON:
            return UpdateMessages.invalidResponse
        case .missingTag, .invalidVersion:
            return UpdateMessages.invalidVersion
        case .invalidHTMLURL, .invalidAssetURL:
            return UpdateMessages.invalidURL
        case .untrustedHTMLURL, .untrustedAssetURL:
            return UpdateMessages.untrustedURL
        case .responseTooLarge:
            return UpdateMessages.responseTooLarge
        }
    }

    static func message(for error: Error) -> String {
        if isCancellation(error) { return UpdateMessages.cancelled }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
                 .internationalRoamingOff:
                return UpdateMessages.networkUnavailable
            case .timedOut:
                return UpdateMessages.timeout
            default:
                return UpdateMessages.networkUnavailable
            }
        }
        if let transportError = error as? UpdateTransportError {
            switch transportError {
            case .insecureURL: return UpdateMessages.invalidURL
            case .untrustedURL: return UpdateMessages.untrustedURL
            case .insecureRedirect: return UpdateMessages.insecureRedirect
            case .untrustedRedirect: return UpdateMessages.untrustedRedirect
            case .responseTooLarge: return UpdateMessages.responseTooLarge
            case .packageTooLarge: return UpdateMessages.packageTooLarge
            case .notHTTP: return UpdateMessages.invalidResponse
            }
        }
        if let parseError = error as? UpdateParseError {
            return message(for: parseError)
        }
        if let failure = error as? UpdateDownloadFailure {
            return failure.message
        }
        return UpdateMessages.downloadFailed
    }

    static func headerValue(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

// MARK: - HTTP transport

struct UpdateHTTPResponse: Equatable {
    let data: Data
    let statusCode: Int
    let headers: [String: String]
    let expectedContentLength: Int64

    init(
        data: Data = Data(),
        statusCode: Int,
        headers: [String: String] = [:],
        expectedContentLength: Int64 = 0
    ) {
        self.data = data
        self.statusCode = statusCode
        self.headers = headers
        self.expectedContentLength = expectedContentLength
    }

    var isSuccess: Bool { (200..<300).contains(statusCode) }

    func header(_ name: String) -> String? {
        UpdateErrorMapper.headerValue(name, in: headers)
    }
}

protocol UpdateTransport {
    func send(_ request: URLRequest) async throws -> UpdateHTTPResponse
    func download(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> UpdateHTTPResponse
}

enum UpdateRequestFactory {
    static func releaseRequest(currentVersion: SemanticVersion?) -> URLRequest {
        var request = URLRequest(url: UpdateCheckerConstants.latestReleaseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = UpdateCheckerConstants.apiTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(
            "\(UpdateCheckerConstants.userAgentProduct)/\(currentVersion?.description ?? "unknown")",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    static func assetRequest(url: URL, accept: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(UpdateCheckerConstants.userAgentProduct, forHTTPHeaderField: "User-Agent")
        return request
    }
}

private func updateHeaders(from response: HTTPURLResponse) -> [String: String] {
    var headers: [String: String] = [:]
    for (key, value) in response.allHeaderFields {
        if let key = key as? String {
            headers[key] = "\(value)"
        }
    }
    return headers
}

private func redirectFailure(for request: URLRequest) -> UpdateTransportError {
    if !UpdateURLPolicy.isSecureHTTPS(request.url) { return .insecureRedirect }
    return .untrustedRedirect
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let maxBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UpdateHTTPResponse, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var finished = false
    private var cancelled = false

    init(
        destination: URL,
        maxBytes: Int64 = UpdateCheckerConstants.maxPackageBytes,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        self.destination = destination
        self.maxBytes = maxBytes
        self.onProgress = onProgress
    }

    func start(
        session: URLSession,
        task: URLSessionDownloadTask,
        continuation: CheckedContinuation<UpdateHTTPResponse, Error>
    ) -> Bool {
        lock.lock()
        self.session = session
        self.task = task
        self.continuation = continuation
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
            finish(.failure(URLError(.cancelled)))
            return false
        }
        return true
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let currentTask = task
        lock.unlock()
        currentTask?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if UpdateDownloadLimitPolicy.exceedsLimit(
            written: totalBytesWritten,
            expected: totalBytesExpectedToWrite,
            maxBytes: maxBytes
        ) {
            abortOversizedDownload(downloadTask)
            return
        }
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    private func abortOversizedDownload(_ downloadTask: URLSessionDownloadTask) {
        downloadTask.cancel()
        finish(.failure(UpdateTransportError.packageTooLarge))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            finish(.failure(UpdateTransportError.notHTTP))
            return
        }
        if let finalURL = http.url {
            if !UpdateURLPolicy.isSecureHTTPS(finalURL) {
                finish(.failure(UpdateTransportError.insecureRedirect))
                return
            }
            if !UpdateURLPolicy.isTrustedAssetURL(finalURL) {
                finish(.failure(UpdateTransportError.untrustedRedirect))
                return
            }
        }
        if UpdateDownloadLimitPolicy.exceedsLimit(
            written: 0,
            contentLength: http.expectedContentLength,
            maxBytes: maxBytes
        ) {
            try? FileManager.default.removeItem(at: location)
            finish(.failure(UpdateTransportError.packageTooLarge))
            return
        }
        let fileManager = FileManager.default
        if let attrs = try? fileManager.attributesOfItem(atPath: location.path),
           let size = (attrs[.size] as? NSNumber)?.int64Value,
           UpdateDownloadLimitPolicy.exceedsLimit(written: size, maxBytes: maxBytes) {
            try? fileManager.removeItem(at: location)
            finish(.failure(UpdateTransportError.packageTooLarge))
            return
        }
        let response = UpdateHTTPResponse(
            data: Data(),
            statusCode: http.statusCode,
            headers: updateHeaders(from: http),
            expectedContentLength: http.expectedContentLength
        )
        guard (200..<300).contains(http.statusCode) else {
            finish(.success(response))
            return
        }
        do {
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: location, to: destination)
            finish(.success(response))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        } else {
            finish(.failure(URLError(.badServerResponse)))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if UpdateURLPolicy.allowsRedirect(to: request) {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
            finish(.failure(redirectFailure(for: request)))
        }
    }

    private func finish(_ result: Result<UpdateHTTPResponse, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()

        if let continuation {
            switch result {
            case .success(let response):
                continuation.resume(returning: response)
            case .failure(let error):
                continuation.resume(throwing: error)
            }
        }
        session?.finishTasksAndInvalidate()
    }
}

private final class UpdateDataDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UpdateHTTPResponse, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var response: HTTPURLResponse?
    private var data = Data()
    private var finished = false
    private var cancelled = false

    init(maxBytes: Int) {
        self.maxBytes = maxBytes
    }

    func start(
        session: URLSession,
        task: URLSessionDataTask,
        continuation: CheckedContinuation<UpdateHTTPResponse, Error>
    ) -> Bool {
        lock.lock()
        self.session = session
        self.task = task
        self.continuation = continuation
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
            finish(.failure(URLError(.cancelled)))
            return false
        }
        return true
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let currentTask = task
        lock.unlock()
        currentTask?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(UpdateTransportError.notHTTP))
            return
        }
        if let finalURL = http.url {
            if !UpdateURLPolicy.isSecureHTTPS(finalURL) {
                completionHandler(.cancel)
                finish(.failure(UpdateTransportError.insecureRedirect))
                return
            }
            if !UpdateURLPolicy.isTrustedGitHubURL(finalURL) {
                completionHandler(.cancel)
                finish(.failure(UpdateTransportError.untrustedRedirect))
                return
            }
        }
        if http.expectedContentLength > Int64(maxBytes) {
            completionHandler(.cancel)
            finish(.failure(UpdateTransportError.responseTooLarge))
            return
        }
        lock.lock()
        self.response = http
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if self.data.count + data.count > maxBytes {
            lock.unlock()
            dataTask.cancel()
            finish(.failure(UpdateTransportError.responseTooLarge))
            return
        }
        self.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        lock.lock()
        let http = response
        let collected = data
        lock.unlock()
        guard let http else {
            finish(.failure(UpdateTransportError.notHTTP))
            return
        }
        finish(.success(UpdateHTTPResponse(
            data: collected,
            statusCode: http.statusCode,
            headers: updateHeaders(from: http),
            expectedContentLength: http.expectedContentLength
        )))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if UpdateURLPolicy.allowsRedirect(to: request) || UpdateURLPolicy.isTrustedGitHubURL(request.url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
            finish(.failure(redirectFailure(for: request)))
        }
    }

    private func finish(_ result: Result<UpdateHTTPResponse, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()

        if let continuation {
            switch result {
            case .success(let response):
                continuation.resume(returning: response)
            case .failure(let error):
                continuation.resume(throwing: error)
            }
        }
        session?.finishTasksAndInvalidate()
    }
}

final class URLSessionUpdateTransport: UpdateTransport {
    let maxPackageBytes: Int64

    init(maxPackageBytes: Int64 = UpdateCheckerConstants.maxPackageBytes) {
        self.maxPackageBytes = maxPackageBytes
    }

    func send(_ request: URLRequest) async throws -> UpdateHTTPResponse {
        guard UpdateURLPolicy.isSecureHTTPS(request.url) else {
            throw UpdateTransportError.insecureURL
        }
        guard UpdateURLPolicy.isTrustedGitHubURL(request.url) else {
            throw UpdateTransportError.untrustedURL
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = UpdateCheckerConstants.apiTimeout
        configuration.timeoutIntervalForResource = max(UpdateCheckerConstants.apiTimeout * 2, 30)
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil

        let delegate = UpdateDataDelegate(maxBytes: UpdateCheckerConstants.maxReleaseJSONBytes)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: URLError(.cancelled))
                    session.invalidateAndCancel()
                    return
                }
                if delegate.start(session: session, task: task, continuation: continuation) {
                    task.resume()
                }
            }
        } onCancel: {
            delegate.cancel()
        }
    }

    func download(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> UpdateHTTPResponse {
        guard UpdateURLPolicy.isSecureHTTPS(request.url) else {
            throw UpdateTransportError.insecureURL
        }
        guard UpdateURLPolicy.isTrustedAssetURL(request.url) else {
            throw UpdateTransportError.untrustedURL
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = UpdateCheckerConstants.downloadRequestTimeout
        configuration.timeoutIntervalForResource = UpdateCheckerConstants.downloadResourceTimeout
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil

        let delegate = UpdateDownloadDelegate(
            destination: destination,
            maxBytes: maxPackageBytes,
            onProgress: onProgress
        )
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: request)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: URLError(.cancelled))
                    session.invalidateAndCancel()
                    return
                }
                if delegate.start(session: session, task: task, continuation: continuation) {
                    task.resume()
                }
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

// MARK: - Checksums and filenames

enum UpdateFilenameSanitizer {
    static func safePackageName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == raw else { return nil }
        guard trimmed.lowercased().hasSuffix(".pkg") else { return nil }
        guard !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains("..") else {
            return nil
        }
        guard trimmed.utf8.count <= 200 else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else {
            return nil
        }
        return trimmed
    }
}

enum UpdateChecksumDecision: Equatable {
    case verified
    case mismatch
    case malformed
}

enum UpdateChecksumParser {
    static func parse(
        data: Data,
        packageName: String? = nil
    ) -> Result<String, UpdateChecksumParseError> {
        guard !data.isEmpty else { return .failure(.empty) }
        guard data.count <= UpdateCheckerConstants.maxChecksumBytes else {
            return .failure(.malformed)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(.malformed)
        }
        let lines = text
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return .failure(.empty) }

        var candidates: [(hash: String, filename: String?)] = []
        for line in lines {
            if let parsed = parseLine(line) {
                candidates.append(parsed)
            }
        }
        guard !candidates.isEmpty else { return .failure(.malformed) }

        if let packageName, !packageName.isEmpty {
            if let matching = candidates.first(where: { candidate in
                guard let filename = candidate.filename else { return false }
                let normalized = filename.hasPrefix("*") ? String(filename.dropFirst()) : filename
                return (normalized as NSString).lastPathComponent
                    .caseInsensitiveCompare(packageName) == .orderedSame
            }) {
                return .success(matching.hash)
            }
        }
        if candidates.count == 1, let only = candidates.first {
            return .success(only.hash)
        }
        if let first = candidates.first, candidates.allSatisfy({ $0.hash == first.hash }) {
            return .success(first.hash)
        }
        return .failure(.malformed)
    }

    private static func parseLine(_ line: String) -> (hash: String, filename: String?)? {
        let parts = line
            .split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        if let first = parts.first, let hash = normalizeHex(first) {
            let filename = parts.count > 1
                ? parts[1].trimmingCharacters(in: .whitespaces)
                : nil
            return (hash, filename)
        }
        if line.uppercased().hasPrefix("SHA256") {
            if let equalsIndex = line.lastIndex(of: "=") {
                let hashPart = line[line.index(after: equalsIndex)...]
                    .trimmingCharacters(in: .whitespaces)
                if let hash = normalizeHex(hashPart) {
                    let prefix = line[..<equalsIndex]
                    var filename: String?
                    if let open = prefix.firstIndex(of: "("),
                       let close = prefix.lastIndex(of: ")"),
                       open < close {
                        filename = String(prefix[prefix.index(after: open)..<close])
                    }
                    return (hash, filename)
                }
            }
        }
        return nil
    }

    static func normalizeHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 64,
              trimmed.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return trimmed.lowercased()
    }
}

enum UpdateChecksumParseError: Error, Equatable {
    case empty
    case malformed
}

enum UpdateChecksumPolicy {
    static func decide(expected: String, actual: String) -> UpdateChecksumDecision {
        guard let normalizedExpected = UpdateChecksumParser.normalizeHex(expected),
              let normalizedActual = UpdateChecksumParser.normalizeHex(actual) else {
            return .malformed
        }
        return normalizedExpected == normalizedActual ? .verified : .mismatch
    }
}

enum UpdateSHA256Hasher {
    static let chunkSize = 64 * 1024

    static func hash(fileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func hash(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Core checker

final class UpdateCheckerCore {
    let transport: UpdateTransport
    let currentVersion: SemanticVersion?
    let downloadDirectory: URL
    let maxPackageBytes: Int64
    private let log: (String, KLog.LogLevel) -> Void
    private let hashFile: (URL) -> String?

    init(
        transport: UpdateTransport = URLSessionUpdateTransport(),
        currentVersion: SemanticVersion?,
        downloadDirectory: URL = UpdateInstallHandoff.defaultDownloadDirectory(),
        maxPackageBytes: Int64 = UpdateCheckerConstants.maxPackageBytes,
        log: @escaping (String, KLog.LogLevel) -> Void = { message, level in
            KLog.log(message, level: level)
        },
        hashFile: @escaping (URL) -> String? = { UpdateSHA256Hasher.hash(fileAt: $0) }
    ) {
        self.transport = transport
        self.currentVersion = currentVersion
        self.downloadDirectory = downloadDirectory
        self.maxPackageBytes = maxPackageBytes
        self.log = log
        self.hashFile = hashFile
    }

    func check() async -> UpdateState {
        guard let currentVersion else {
            let message = UpdateMessages.currentVersionUnknown
            log("[Update] Check failed: \(message)", .warn)
            return .failed(message: message)
        }
        guard UpdateURLPolicy.isSecureHTTPS(UpdateCheckerConstants.latestReleaseURL) else {
            return .failed(message: UpdateMessages.invalidURL)
        }

        log("[Update] Checking GitHub Releases", .info)
        let request = UpdateRequestFactory.releaseRequest(currentVersion: currentVersion)
        do {
            let response = try await transport.send(request)
            guard response.statusCode == 200 else {
                let message = UpdateErrorMapper.message(
                    forStatusCode: response.statusCode,
                    headers: response.headers
                )
                log("[Update] Check failed: \(message)", .warn)
                return .failed(message: message)
            }
            guard response.data.count <= UpdateCheckerConstants.maxReleaseJSONBytes else {
                let message = UpdateMessages.invalidResponse
                log("[Update] Check failed: \(message)", .warn)
                return .failed(message: message)
            }
            let release: GitHubRelease
            switch GitHubReleaseParser.parse(response.data) {
            case .success(let parsed):
                release = parsed
            case .failure(let parseError):
                let message = UpdateErrorMapper.message(for: parseError)
                log("[Update] Check failed: \(message)", .warn)
                return .failed(message: message)
            }
            let state = UpdateVersionEvaluator.evaluate(
                release: release,
                currentVersion: currentVersion
            )
            switch state {
            case .updateAvailable(let info):
                log("[Update] Update available: \(info.version.description)", .info)
            case .upToDate:
                log("[Update] Already up to date", .info)
            default:
                break
            }
            return state
        } catch {
            if UpdateErrorMapper.isCancellation(error) {
                log("[Update] Check cancelled", .info)
                return .idle
            }
            let message = UpdateErrorMapper.message(for: error)
            log("[Update] Check failed: \(message)", .warn)
            return .failed(message: message)
        }
    }

    func download(
        info: UpdateInfo,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }
    ) async -> UpdateDownloadState {
        guard let package = info.packageAsset else {
            return failDownload(UpdateMessages.missingPackage)
        }
        guard UpdateURLPolicy.isSecureHTTPS(package.downloadURL) else {
            return failDownload(UpdateMessages.invalidURL)
        }
        guard UpdateURLPolicy.isTrustedAssetURL(package.downloadURL) else {
            return failDownload(UpdateMessages.untrustedURL)
        }
        if package.size > maxPackageBytes {
            return failDownload(UpdateMessages.packageTooLarge)
        }
        guard let safeName = UpdateFilenameSanitizer.safePackageName(package.name) else {
            return failDownload(UpdateMessages.invalidPackageName)
        }
        // Fail closed: never download or hand off an installer without a
        // published SHA-256 checksum asset.
        guard let checksumAsset = info.checksumAsset else {
            return failDownload(UpdateMessages.checksumRequired)
        }
        guard UpdateURLPolicy.isSecureHTTPS(checksumAsset.downloadURL) else {
            return failDownload(UpdateMessages.invalidURL)
        }
        guard UpdateURLPolicy.isTrustedAssetURL(checksumAsset.downloadURL) else {
            return failDownload(UpdateMessages.untrustedURL)
        }

        let fileManager = FileManager.default
        let destination = downloadDirectory.appendingPathComponent(safeName, isDirectory: false)
        do {
            try fileManager.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
        } catch {
            return failDownload(UpdateMessages.downloadFailed)
        }

        log("[Update] Download started (expectedBytes=\(max(0, package.size)))", .info)
        let request = UpdateRequestFactory.assetRequest(
            url: package.downloadURL,
            accept: "application/octet-stream",
            timeout: UpdateCheckerConstants.downloadRequestTimeout
        )

        do {
            let response = try await transport.download(request, to: destination, onProgress: onProgress)
            guard response.statusCode == 200 else {
                removeIfExists(destination)
                let message = UpdateErrorMapper.message(
                    forStatusCode: response.statusCode,
                    headers: response.headers
                )
                log("[Update] Download failed: \(message)", .warn)
                return .failed(message: message)
            }
            guard fileManager.fileExists(atPath: destination.path) else {
                return failDownload(UpdateMessages.downloadFailed)
            }
            // Enforce the package byte limit against the actual received bytes,
            // not only trusted GitHub metadata.
            if UpdateDownloadLimitPolicy.exceedsLimit(
                written: 0,
                contentLength: response.expectedContentLength,
                maxBytes: maxPackageBytes
            ) {
                removeIfExists(destination)
                return failDownload(UpdateMessages.packageTooLarge)
            }
            if let attrs = try? fileManager.attributesOfItem(atPath: destination.path),
               let actualSize = (attrs[.size] as? NSNumber)?.int64Value,
               UpdateDownloadLimitPolicy.exceedsLimit(written: actualSize, maxBytes: maxPackageBytes) {
                removeIfExists(destination)
                return failDownload(UpdateMessages.packageTooLarge)
            }

            let verifiedHash = try await verifyChecksum(
                asset: checksumAsset,
                packageName: safeName,
                packageURL: destination
            )
            let result = UpdateDownloadResult(
                fileURL: destination,
                packageName: safeName,
                verified: true,
                sha256: verifiedHash
            )
            log("[Update] Download completed (verified=\(result.verified))", .info)
            return .downloaded(result)
        } catch {
            removeIfExists(destination)
            if UpdateErrorMapper.isCancellation(error) {
                log("[Update] Download cancelled", .info)
                return .cancelled
            }
            let message = (error as? UpdateDownloadFailure)?.message
                ?? UpdateErrorMapper.message(for: error)
            log("[Update] Download failed: \(message)", .warn)
            return .failed(message: message)
        }
    }

    private func verifyChecksum(
        asset: GitHubReleaseAsset,
        packageName: String,
        packageURL: URL
    ) async throws -> String {
        guard UpdateURLPolicy.isSecureHTTPS(asset.downloadURL) else {
            throw UpdateDownloadFailure(message: UpdateMessages.invalidURL)
        }
        guard UpdateURLPolicy.isTrustedAssetURL(asset.downloadURL) else {
            throw UpdateDownloadFailure(message: UpdateMessages.untrustedURL)
        }
        let request = UpdateRequestFactory.assetRequest(
            url: asset.downloadURL,
            accept: "text/plain",
            timeout: UpdateCheckerConstants.apiTimeout
        )
        let response = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw UpdateDownloadFailure(
                message: UpdateErrorMapper.message(
                    forStatusCode: response.statusCode,
                    headers: response.headers
                )
            )
        }
        guard response.data.count <= UpdateCheckerConstants.maxChecksumBytes else {
            throw UpdateDownloadFailure(message: UpdateMessages.checksumMalformed)
        }
        let expected: String
        switch UpdateChecksumParser.parse(data: response.data, packageName: packageName) {
        case .success(let hash):
            expected = hash
        case .failure:
            throw UpdateDownloadFailure(message: UpdateMessages.checksumMalformed)
        }
        guard let actual = hashFile(packageURL) else {
            throw UpdateDownloadFailure(message: UpdateMessages.downloadFailed)
        }
        switch UpdateChecksumPolicy.decide(expected: expected, actual: actual) {
        case .verified:
            return actual
        case .mismatch:
            throw UpdateDownloadFailure(message: UpdateMessages.checksumMismatch)
        case .malformed:
            throw UpdateDownloadFailure(message: UpdateMessages.checksumMalformed)
        }
    }

    private func failDownload(_ message: String) -> UpdateDownloadState {
        log("[Update] Download failed: \(message)", .warn)
        return .failed(message: message)
    }

    private func removeIfExists(_ url: URL) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
    }
}

// MARK: - Install handoff

enum UpdateInstallHandoff {
    static func defaultDownloadDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Apfelbindung", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    static func isDownloadedPackage(_ url: URL, within directory: URL? = nil) -> Bool {
        guard url.isFileURL,
              url.pathExtension.lowercased() == "pkg",
              UpdateFilenameSanitizer.safePackageName(url.lastPathComponent) != nil else {
            return false
        }
        if let directory {
            let packagePath = url.standardizedFileURL.path
            let directoryPath = directory.standardizedFileURL.path
            guard packagePath.hasPrefix(directoryPath + "/") else { return false }
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// True only when the downloaded package is safe to hand to Installer.app:
    /// it must exist inside the updates directory AND the checksum must have
    /// been verified.
    static func canOpenInstaller(at url: URL, within directory: URL? = nil, verified: Bool) -> Bool {
        verified && isDownloadedPackage(url, within: directory)
    }

    /// Opens the downloaded `.pkg` in Installer.app so the user confirms the
    /// installation in the system UI. Apfelbindung never installs silently and
    /// refuses unverified packages.
    @MainActor
    static func openInstaller(at url: URL, within directory: URL? = nil, verified: Bool) -> Bool {
        guard canOpenInstaller(at: url, within: directory, verified: verified) else { return false }
        #if canImport(AppKit)
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }

    @MainActor
    static func revealInFinder(at url: URL, within directory: URL? = nil) -> Bool {
        guard isDownloadedPackage(url, within: directory) else { return false }
        #if canImport(AppKit)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
        #else
        return false
        #endif
    }
}

// MARK: - Observable checker for Settings

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var state: UpdateState = .idle
    @Published private(set) var downloadState: UpdateDownloadState = .idle

    private let core: UpdateCheckerCore
    private var checkTask: Task<UpdateState, Never>?
    private var downloadTask: Task<UpdateDownloadState, Never>?
    private var checkGeneration = 0
    private var downloadGeneration = 0

    init(
        transport: UpdateTransport = URLSessionUpdateTransport(),
        currentVersion: SemanticVersion? = UpdateChecker.bundleVersion(),
        downloadDirectory: URL = UpdateInstallHandoff.defaultDownloadDirectory()
    ) {
        self.core = UpdateCheckerCore(
            transport: transport,
            currentVersion: currentVersion,
            downloadDirectory: downloadDirectory
        )
    }

    nonisolated static func bundleVersion() -> SemanticVersion? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return nil
        }
        return SemanticVersion.parse(raw)
    }

    var currentVersion: SemanticVersion? { core.currentVersion }

    var availableUpdate: UpdateInfo? {
        if case .updateAvailable(let info) = state { return info }
        return nil
    }

    var downloadedPackage: UpdateDownloadResult? {
        if case .downloaded(let result) = downloadState { return result }
        return nil
    }

    var failureMessage: String? {
        if case .failed(let message) = state { return message }
        if case .failed(let message) = downloadState { return message }
        return nil
    }

    func checkForUpdates() async {
        checkGeneration += 1
        let generation = checkGeneration
        checkTask?.cancel()
        state = .checking
        let task = Task { await core.check() }
        checkTask = task
        let result = await task.value
        guard generation == checkGeneration else { return }
        state = result
    }

    func cancelCheck() {
        checkGeneration += 1
        checkTask?.cancel()
        checkTask = nil
        state = .idle
    }

    func downloadAvailableUpdate() async {
        guard case .updateAvailable(let info) = state else { return }
        downloadGeneration += 1
        let generation = downloadGeneration
        downloadTask?.cancel()
        let expectedBytes = min(max(0, info.packageAsset?.size ?? 0), core.maxPackageBytes)
        downloadState = .downloading(
            UpdateDownloadProgress(receivedBytes: 0, expectedBytes: expectedBytes)
        )
        let task = Task {
            await core.download(info: info) { [weak self] received, expected in
                let progress = UpdateDownloadProgress(receivedBytes: received, expectedBytes: expected)
                Task { @MainActor [weak self] in
                    guard let self, generation == self.downloadGeneration else { return }
                    guard case .downloading(let current) = self.downloadState else { return }
                    guard progress.receivedBytes >= current.receivedBytes else { return }
                    self.downloadState = .downloading(progress)
                }
            }
        }
        downloadTask = task
        let result = await task.value
        guard generation == downloadGeneration else { return }
        downloadState = result
    }

    func cancelDownload() {
        downloadGeneration += 1
        downloadTask?.cancel()
        downloadTask = nil
        downloadState = .cancelled
    }

    func openDownloadedInstaller() -> Bool {
        guard case .downloaded(let result) = downloadState, result.verified else { return false }
        return UpdateInstallHandoff.openInstaller(
            at: result.fileURL,
            within: core.downloadDirectory,
            verified: result.verified
        )
    }

    func revealDownloadedInstaller() -> Bool {
        guard case .downloaded(let result) = downloadState else { return false }
        return UpdateInstallHandoff.revealInFinder(
            at: result.fileURL,
            within: core.downloadDirectory
        )
    }
}
