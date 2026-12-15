import XCTest

private final class FakeUpdateTransport: UpdateTransport, @unchecked Sendable {
    var response: Result<UpdateHTTPResponse, Error>
    private(set) var sentRequests: [URLRequest] = []

    init(response: Result<UpdateHTTPResponse, Error>) {
        self.response = response
    }

    func send(_ request: URLRequest) async throws -> UpdateHTTPResponse {
        sentRequests.append(request)
        return try response.get()
    }

    func download(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> UpdateHTTPResponse {
        try response.get()
    }
}

final class UpdateCheckerTests: XCTestCase {
    private let checksumHash = String(repeating: "a", count: 64)

    private func parseError(_ data: Data) -> UpdateParseError? {
        if case .failure(let error) = GitHubReleaseParser.parse(data) {
            return error
        }
        return nil
    }

    private func makeAsset(
        _ name: String,
        url: String = "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/Apfelbindung-4.1.0.pkg",
        size: Int64 = 1,
        contentType: String? = nil
    ) -> GitHubReleaseAsset {
        GitHubReleaseAsset(
            name: name,
            downloadURL: URL(string: url) ?? URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/fallback.pkg")!,
            size: size,
            contentType: contentType
        )
    }

    private func releaseData(
        tag: String = "v4.1.0",
        html: String = "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.1.0",
        publishedAt: String? = "2026-12-14T10:00:00Z",
        assets: [[String: Any]] = []
    ) -> Data {
        var object: [String: Any] = [
            "tag_name": tag,
            "html_url": html,
            "body": "Release notes",
            "assets": assets
        ]
        if let publishedAt { object["published_at"] = publishedAt }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    // MARK: - Semver and URL policy

    func testSemanticVersionParsingPrecedenceAndEquality() {
        let parsed = SemanticVersion.parse("v4.0.0")
        XCTAssertEqual(parsed?.major, 4)
        XCTAssertEqual(parsed?.minor, 0)
        XCTAssertEqual(parsed?.patch, 0)
        XCTAssertEqual(parsed?.description, "4.0.0")
        XCTAssertEqual(SemanticVersion.parse("v4.0.0"), SemanticVersion.parse("4.0.0"))
        XCTAssertEqual(SemanticVersion.parse("V4.1.2"), SemanticVersion.parse("4.1.2"))
        XCTAssertEqual(SemanticVersion.parse("4.0.0+build.7"), SemanticVersion.parse("4.0.0"), "Build metadata is ignored")
        XCTAssertEqual(SemanticVersion.parse("4.0.0-beta.2+build.9")?.description, "4.0.0-beta.2")
        XCTAssertEqual(SemanticVersion.parse("4.0.0-beta.2+build.9"), SemanticVersion.parse("4.0.0-beta.2"))

        for invalid in [
            "", "v", "4.0", "4.0.0.0", "4.0.x", "v4.0.0-", "04.0.0", "4.0.0-01",
            "4.0.0-beta..1", "4.0.0+bad..meta", "4.0.0 ", "4.0.0 ", "nightly"
        ] {
            XCTAssertNil(SemanticVersion.parse(invalid), "Expected invalid semver: \(invalid)")
        }

        let ordered = [
            "4.0.0-alpha", "4.0.0-alpha.1", "4.0.0-alpha.beta", "4.0.0-beta",
            "4.0.0-beta.2", "4.0.0-beta.11", "4.0.0-rc.1", "4.0.0"
        ].compactMap(SemanticVersion.parse)
        XCTAssertEqual(ordered.count, 8)
        for index in 0..<(ordered.count - 1) {
            XCTAssertLessThan(ordered[index], ordered[index + 1])
            XCTAssertFalse(ordered[index + 1] < ordered[index])
        }
        let numeric = SemanticVersion.parse("1.0.0-1")
        let alpha = SemanticVersion.parse("1.0.0-alpha")
        XCTAssertTrue(numeric != nil && alpha != nil && numeric! < alpha!)
        XCTAssertLessThan(SemanticVersion.parse("4.0.0-rc.1")!, SemanticVersion.parse("4.0.0")!)
        XCTAssertLessThan(SemanticVersion.parse("4.0.9")!, SemanticVersion.parse("4.1.0")!)
        XCTAssertLessThan(SemanticVersion.parse("4.0.9")!, SemanticVersion.parse("5.0.0")!)
        XCTAssertFalse(SemanticVersion.parse("4.0.0")! < SemanticVersion.parse("4.0.0")!)
        XCTAssertEqual(Set([SemanticVersion.parse("4.0.0")!, SemanticVersion.parse("v4.0.0")!]).count, 1)
    }

    func testURLPolicyAndRequestFactory() {
        XCTAssertTrue(UpdateURLPolicy.isSecureHTTPS(UpdateCheckerConstants.latestReleaseURL))
        XCTAssertEqual(
            UpdateCheckerConstants.latestReleaseURL.absoluteString,
            "https://api.github.com/repos/rockmadehome/Apfelbindung/releases/latest"
        )
        XCTAssertTrue(UpdateURLPolicy.isSecureHTTPS(URL(string: "https://github.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "http://github.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "https://user:pass@example.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "https://user@example.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "ftp://example.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "file:///tmp/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(nil))
        XCTAssertFalse(UpdateURLPolicy.isSecureHTTPS(URL(string: "https://github.com:8443/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")))

        let trustedReleaseURL = "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg"
        XCTAssertTrue(UpdateURLPolicy.isTrustedAssetURL(URL(string: trustedReleaseURL)))
        XCTAssertTrue(UpdateURLPolicy.isTrustedGitHubURL(UpdateCheckerConstants.latestReleaseURL))
        XCTAssertTrue(UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://objects.githubusercontent.com/x")))
        XCTAssertTrue(UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://release-assets.githubusercontent.com/x")))
        XCTAssertFalse(UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://example.com/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://github.com/other/Apfelbindung/releases/download/v4.0.0/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://github.com/rockmadehome/Apfelbindung/raw/main/a.pkg")))
        XCTAssertFalse(UpdateURLPolicy.isTrustedAssetURL(URL(string: "http://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")))
        XCTAssertTrue(UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "https://release-assets.githubusercontent.com/x")!)))
        XCTAssertTrue(UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: trustedReleaseURL)!)))
        XCTAssertFalse(UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "https://example.com/x")!)))
        XCTAssertFalse(UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "http://example.com/x")!)))
        XCTAssertFalse(UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "http://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")!)))

        let request = UpdateRequestFactory.releaseRequest(currentVersion: SemanticVersion.parse("4.0.0"))
        XCTAssertEqual(request.url, UpdateCheckerConstants.latestReleaseURL)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Apfelbindung/4.0.0")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.timeoutInterval, UpdateCheckerConstants.apiTimeout)
        XCTAssertEqual(
            UpdateRequestFactory.releaseRequest(currentVersion: nil).value(forHTTPHeaderField: "User-Agent"),
            "Apfelbindung/unknown"
        )

        let assetURL = URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")!
        let assetRequest = UpdateRequestFactory.assetRequest(url: assetURL, accept: "application/octet-stream", timeout: 30)
        XCTAssertEqual(assetRequest.url, assetURL)
        XCTAssertEqual(assetRequest.httpMethod, "GET")
        XCTAssertEqual(assetRequest.timeoutInterval, 30)
        XCTAssertEqual(assetRequest.value(forHTTPHeaderField: "Accept"), "application/octet-stream")
        XCTAssertEqual(assetRequest.value(forHTTPHeaderField: "User-Agent"), "Apfelbindung")
        XCTAssertNil(assetRequest.value(forHTTPHeaderField: "Authorization"))
    }

    // MARK: - Release parser and asset selector

    func testGitHubReleaseParserValidAndInvalidResponses() throws {
        let pkg = makeAsset(
            "Apfelbindung-4.1.0.pkg",
            url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/Apfelbindung-4.1.0.pkg",
            size: 12345,
            contentType: "application/octet-stream"
        )
        let data = releaseData(assets: [[
            "name": "Apfelbindung-4.1.0.pkg",
            "browser_download_url": pkg.downloadURL.absoluteString,
            "size": 12345,
            "content_type": "application/octet-stream"
        ]])
        guard case .success(let release) = GitHubReleaseParser.parse(data) else {
            XCTFail("Valid release JSON should parse")
            return
        }
        XCTAssertEqual(release.tagName, "v4.1.0")
        XCTAssertEqual(release.version, SemanticVersion.parse("4.1.0"))
        XCTAssertEqual(release.htmlURL.absoluteString, "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.1.0")
        XCTAssertEqual(release.body, "Release notes")
        XCTAssertNotNil(release.publishedAt)
        XCTAssertEqual(release.assets.count, 1)
        XCTAssertEqual(release.assets.first, pkg)

        let fractional = releaseData(publishedAt: "2026-12-14T10:00:00.500Z")
        guard case .success(let fractionalRelease) = GitHubReleaseParser.parse(fractional) else {
            XCTFail("Fractional ISO8601 date should parse")
            return
        }
        XCTAssertNotNil(fractionalRelease.publishedAt)
        let missingDate = releaseData(publishedAt: nil)
        guard case .success(let noDateRelease) = GitHubReleaseParser.parse(missingDate) else {
            XCTFail("Missing date is optional")
            return
        }
        XCTAssertNil(noDateRelease.publishedAt)

        XCTAssertEqual(parseError(Data()), .emptyResponse)
        XCTAssertEqual(parseError(Data(repeating: 0x20, count: UpdateCheckerConstants.maxReleaseJSONBytes + 1)), .responseTooLarge)
        XCTAssertEqual(parseError(Data("not json".utf8)), .malformedJSON)
        XCTAssertEqual(parseError(releaseData(tag: "")), .missingTag)
        let noTag = try JSONSerialization.data(withJSONObject: ["html_url": "https://example.com"])
        XCTAssertEqual(parseError(noTag), .missingTag)
        XCTAssertEqual(parseError(releaseData(tag: "not-a-version")), .invalidVersion)
        XCTAssertEqual(parseError(releaseData(html: "http://example.com/release")), .invalidHTMLURL)
        XCTAssertEqual(parseError(releaseData(html: "not a url")), .invalidHTMLURL)
        XCTAssertEqual(parseError(releaseData(html: "https://example.com/release")), .untrustedHTMLURL)
        XCTAssertEqual(parseError(releaseData(html: "https://github.com/other/repo/releases/tag/v4.1.0")), .untrustedHTMLURL)
        XCTAssertEqual(parseError(releaseData(assets: [[
            "name": "evil.pkg",
            "browser_download_url": "http://example.com/evil.pkg",
            "size": 1
        ]])), .invalidAssetURL)
        XCTAssertEqual(parseError(releaseData(assets: [[
            "name": "evil.pkg",
            "browser_download_url": "https://example.com/evil.pkg",
            "size": 1
        ]])), .untrustedAssetURL)
        XCTAssertEqual(parseError(releaseData(assets: [[
            "name": "evil.pkg",
            "browser_download_url": "https://github.com/other/repo/releases/download/v4.1.0/evil.pkg",
            "size": 1
        ]])), .untrustedAssetURL)
        XCTAssertEqual(parseError(releaseData(assets: [[
            "name": "missing-url.pkg"
        ]])), .invalidAssetURL)
        XCTAssertEqual(parseError(releaseData(assets: [[
            "browser_download_url": "https://example.com/nameless.pkg"
        ]])), .malformedJSON)
        guard case .success(let negativeSize) = GitHubReleaseParser.parse(releaseData(assets: [[
            "name": "a.pkg",
            "browser_download_url": "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/a.pkg",
            "size": -5
        ]])) else {
            XCTFail("Negative size is clamped")
            return
        }
        XCTAssertEqual(negativeSize.assets.first?.size, 0)
    }

    func testAssetSelectionAndFilenameSanitizer() {
        let version = SemanticVersion.parse("4.0.0")!
        let canonical = makeAsset("Apfelbindung-4.0.0.pkg")
        let universal = makeAsset("Apfelbindung-4.0.0-universal.pkg")
        let other = makeAsset("aaa.pkg")
        let checksumExact = makeAsset("Apfelbindung-4.0.0.pkg.sha256")
        let checksumBase = makeAsset("Apfelbindung-4.0.0.sha256")
        let insecure = makeAsset("evil.pkg", url: "http://example.com/evil.pkg")
        let selection = UpdateAssetSelector.select(
            assets: [other, insecure, universal, checksumBase, checksumExact, canonical],
            version: version
        )
        XCTAssertEqual(selection.package, canonical)
        XCTAssertEqual(selection.checksum, checksumExact)

        let baseSelection = UpdateAssetSelector.select(assets: [canonical, checksumBase], version: version)
        XCTAssertEqual(baseSelection.checksum, checksumBase)

        let universalSelection = UpdateAssetSelector.select(
            assets: [universal, makeAsset("Apfelbindung-4.0.0-universal.pkg.sha256")],
            version: version
        )
        XCTAssertEqual(universalSelection.package, universal)
        XCTAssertEqual(universalSelection.checksum?.name, "Apfelbindung-4.0.0-universal.pkg.sha256")

        let fallbackVersioned = UpdateAssetSelector.select(
            assets: [makeAsset("Apfelbindung-4.0.0-other.pkg"), makeAsset("zeta.pkg")],
            version: version
        )
        XCTAssertEqual(fallbackVersioned.package?.name, "Apfelbindung-4.0.0-other.pkg")
        XCTAssertEqual(UpdateAssetSelector.select(assets: [other], version: version).package, other)
        XCTAssertEqual(
            UpdateAssetSelector.select(assets: [makeAsset("Apfelbindung-4.0.0.dmg")], version: version),
            .empty
        )
        XCTAssertEqual(
            UpdateAssetSelector.select(
                assets: [makeAsset("Apfelbindung-4.0.0.pkg", url: "https://example.com/Apfelbindung-4.0.0.pkg")],
                version: version
            ),
            .empty,
            "Untrusted HTTPS hosts must not be selected"
        )
        XCTAssertEqual(UpdateAssetSelector.select(assets: [], version: version), .empty)
        XCTAssertTrue(UpdateAssetSelection.empty.package == nil && UpdateAssetSelection.empty.checksum == nil)

        XCTAssertEqual(UpdateFilenameSanitizer.safePackageName("Apfelbindung-4.0.0.pkg"), "Apfelbindung-4.0.0.pkg")
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName(""))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName(" Apfelbindung-4.0.0.pkg"))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName("file.dmg"))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName("../evil.pkg"))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName("dir/evil.pkg"))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName("bad\nname.pkg"))
        XCTAssertNil(UpdateFilenameSanitizer.safePackageName(String(repeating: "a", count: 197) + ".pkg"))
    }

    func testVersionEvaluatorProgressAndErrorMapping() {
        let releaseVersion = SemanticVersion.parse("4.0.1")!
        let release = GitHubRelease(
            tagName: "v4.0.1",
            version: releaseVersion,
            htmlURL: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.1")!,
            body: "Notes",
            publishedAt: nil,
            assets: [
                makeAsset("Apfelbindung-4.0.1.pkg", url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.1/Apfelbindung-4.0.1.pkg", size: 100),
                makeAsset("Apfelbindung-4.0.1.pkg.sha256", url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.1/Apfelbindung-4.0.1.pkg.sha256", size: 80)
            ]
        )
        let state = UpdateVersionEvaluator.evaluate(release: release, currentVersion: SemanticVersion.parse("4.0.0")!)
        guard case .updateAvailable(let info) = state else {
            XCTFail("Newer release should report an update")
            return
        }
        XCTAssertEqual(info.version, releaseVersion)
        XCTAssertEqual(info.tagName, "v4.0.1")
        XCTAssertEqual(info.packageAsset?.name, "Apfelbindung-4.0.1.pkg")
        XCTAssertEqual(info.checksumAsset?.name, "Apfelbindung-4.0.1.pkg.sha256")
        XCTAssertTrue(info.packageAvailable)
        XCTAssertEqual(UpdateVersionEvaluator.evaluate(release: release, currentVersion: releaseVersion), .upToDate)
        XCTAssertEqual(UpdateVersionEvaluator.evaluate(release: release, currentVersion: SemanticVersion.parse("5.0.0")!), .upToDate)
        let prereleaseCurrent = SemanticVersion.parse("4.0.1-beta.1")!
        guard case .updateAvailable = UpdateVersionEvaluator.evaluate(release: release, currentVersion: prereleaseCurrent) else {
            XCTFail("Stable release is newer than a prerelease")
            return
        }

        let progress = UpdateDownloadProgress.normalized(received: 50, expected: 200)
        XCTAssertEqual(progress.fractionCompleted, 0.25, accuracy: 0.0001)
        XCTAssertFalse(progress.isIndeterminate)
        let clamped = UpdateDownloadProgress(receivedBytes: -10, expectedBytes: -5)
        XCTAssertEqual(clamped.receivedBytes, 0)
        XCTAssertEqual(clamped.expectedBytes, 0)
        XCTAssertTrue(clamped.isIndeterminate)
        XCTAssertEqual(clamped.fractionCompleted, 0)
        let over = UpdateDownloadProgress(receivedBytes: 500, expectedBytes: 200)
        XCTAssertEqual(over.fractionCompleted, 1)

        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 429), UpdateMessages.rateLimited)
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 403, headers: ["X-RateLimit-Remaining": "0"]), UpdateMessages.rateLimited)
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 403, headers: ["retry-after": "60"]), UpdateMessages.rateLimited)
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 403), String(format: String(localized: "GitHub returned an unexpected response (HTTP %@)."), "403"))
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 404), UpdateMessages.notFound)
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 503), String(format: String(localized: "GitHub is temporarily unavailable (HTTP %@). Please try again later."), "503"))
        XCTAssertEqual(UpdateErrorMapper.message(forStatusCode: 418), String(format: String(localized: "GitHub returned an unexpected response (HTTP %@)."), "418"))
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.emptyResponse), UpdateMessages.invalidResponse)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.malformedJSON), UpdateMessages.invalidResponse)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.missingTag), UpdateMessages.invalidVersion)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.invalidVersion), UpdateMessages.invalidVersion)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.invalidHTMLURL), UpdateMessages.invalidURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.invalidAssetURL), UpdateMessages.invalidURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.untrustedHTMLURL), UpdateMessages.untrustedURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.untrustedAssetURL), UpdateMessages.untrustedURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateParseError.responseTooLarge), UpdateMessages.responseTooLarge)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.untrustedURL), UpdateMessages.untrustedURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.untrustedRedirect), UpdateMessages.untrustedRedirect)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.packageTooLarge), UpdateMessages.packageTooLarge)
        XCTAssertFalse(UpdateMessages.checksumRequired.isEmpty)
        XCTAssertTrue(UpdateDownloadLimitPolicy.exceedsLimit(written: 11, maxBytes: 10))
        XCTAssertTrue(UpdateDownloadLimitPolicy.exceedsLimit(written: 1, expected: 11, maxBytes: 10))
        XCTAssertTrue(UpdateDownloadLimitPolicy.exceedsLimit(written: 1, contentLength: 11, maxBytes: 10))
        XCTAssertFalse(UpdateDownloadLimitPolicy.exceedsLimit(written: 10, expected: 10, contentLength: 10, maxBytes: 10))
        XCTAssertFalse(UpdateDownloadLimitPolicy.exceedsLimit(written: 1, expected: -1, maxBytes: 10))
        XCTAssertTrue(UpdateDownloadLimitPolicy.exceedsLimit(written: 0, maxBytes: 0))
        XCTAssertEqual(UpdateErrorMapper.message(for: URLError(.notConnectedToInternet)), UpdateMessages.networkUnavailable)
        XCTAssertEqual(UpdateErrorMapper.message(for: URLError(.timedOut)), UpdateMessages.timeout)
        XCTAssertEqual(UpdateErrorMapper.message(for: URLError(.cancelled)), UpdateMessages.cancelled)
        XCTAssertEqual(UpdateErrorMapper.message(for: CancellationError()), UpdateMessages.cancelled)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.insecureURL), UpdateMessages.invalidURL)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.insecureRedirect), UpdateMessages.insecureRedirect)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.responseTooLarge), UpdateMessages.responseTooLarge)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateTransportError.notHTTP), UpdateMessages.invalidResponse)
        XCTAssertEqual(UpdateErrorMapper.message(for: UpdateDownloadFailure(message: "custom failure")), "custom failure")
        XCTAssertEqual(UpdateErrorMapper.message(for: NSError(domain: "test", code: 1)), UpdateMessages.downloadFailed)
        XCTAssertTrue(UpdateErrorMapper.isCancellation(URLError(.cancelled)))
        XCTAssertTrue(UpdateErrorMapper.isCancellation(CancellationError()))
        XCTAssertFalse(UpdateErrorMapper.isCancellation(URLError(.timedOut)))
        XCTAssertEqual(UpdateErrorMapper.headerValue("retry-after", in: ["Retry-After": "30"]), "30")
        XCTAssertNil(UpdateErrorMapper.headerValue("missing", in: ["Retry-After": "30"]))
    }

    func testChecksumParserPolicyAndHasher() throws {
        let packageName = "Apfelbindung-4.0.0.pkg"
        XCTAssertEqual(
            UpdateChecksumParser.parse(data: Data("\(checksumHash)  \(packageName)\n".utf8), packageName: packageName),
            .success(checksumHash)
        )
        XCTAssertEqual(
            UpdateChecksumParser.parse(data: Data("\(checksumHash) *\(packageName)\r\n".utf8), packageName: packageName),
            .success(checksumHash)
        )
        XCTAssertEqual(
            UpdateChecksumParser.parse(data: Data("SHA256 (\(packageName)) = \(checksumHash.uppercased())\n".utf8), packageName: packageName),
            .success(checksumHash)
        )
        let otherHash = String(repeating: "b", count: 64)
        let multi = Data("\(checksumHash)  other.pkg\n\(otherHash)  \(packageName)\n".utf8)
        XCTAssertEqual(UpdateChecksumParser.parse(data: multi, packageName: packageName), .success(otherHash))
        let conflicting = Data("\(checksumHash)  one.pkg\n\(otherHash)  two.pkg\n".utf8)
        switch UpdateChecksumParser.parse(data: conflicting, packageName: packageName) {
        case .failure(let error):
            XCTAssertEqual(error, .malformed)
        case .success:
            XCTFail("Conflicting checksum lines must be rejected")
        }
        let unanimous = Data("\(checksumHash)  one.pkg\n\(checksumHash)  two.pkg\n".utf8)
        XCTAssertEqual(UpdateChecksumParser.parse(data: unanimous, packageName: nil), .success(checksumHash))
        XCTAssertEqual(UpdateChecksumParser.parse(data: Data(), packageName: packageName), .failure(.empty))
        XCTAssertEqual(UpdateChecksumParser.parse(data: Data("   \n\n".utf8), packageName: packageName), .failure(.empty))
        XCTAssertEqual(UpdateChecksumParser.parse(data: Data("not a checksum".utf8), packageName: packageName), .failure(.malformed))
        XCTAssertEqual(
            UpdateChecksumParser.parse(data: Data((String(repeating: "a", count: 64) + "  a.pkg\n").utf8), packageName: "missing.pkg"),
            .success(checksumHash),
            "A single checksum is accepted when the filename does not match"
        )
        XCTAssertEqual(UpdateChecksumParser.normalizeHex(checksumHash.uppercased()), checksumHash)
        XCTAssertNil(UpdateChecksumParser.normalizeHex("abc"))
        XCTAssertNil(UpdateChecksumParser.normalizeHex(String(repeating: "g", count: 64)))

        XCTAssertEqual(UpdateChecksumPolicy.decide(expected: checksumHash, actual: checksumHash.uppercased()), .verified)
        XCTAssertEqual(UpdateChecksumPolicy.decide(expected: checksumHash, actual: otherHash), .mismatch)
        XCTAssertEqual(UpdateChecksumPolicy.decide(expected: "bad", actual: checksumHash), .malformed)

        let abcHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertEqual(UpdateSHA256Hasher.hash(data: Data("abc".utf8)), abcHash)
        let directory = try makeTestTempDirectory("update-hasher-tests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("payload.bin")
        try Data("abc".utf8).write(to: fileURL)
        XCTAssertEqual(UpdateSHA256Hasher.hash(fileAt: fileURL), abcHash)
        XCTAssertNil(UpdateSHA256Hasher.hash(fileAt: directory.appendingPathComponent("missing.bin")))
    }

    func testCheckerCoreOfflineInjectedTransportAndDownloadValidation() async throws {
        let validRelease = releaseData(tag: "v4.1.0", assets: [[
            "name": "Apfelbindung-4.1.0.pkg",
            "browser_download_url": "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/Apfelbindung-4.1.0.pkg",
            "size": 100
        ]])
        let successTransport = FakeUpdateTransport(
            response: .success(UpdateHTTPResponse(data: validRelease, statusCode: 200))
        )
        let core = UpdateCheckerCore(
            transport: successTransport,
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let state = await core.check()
        guard case .updateAvailable(let info) = state else {
            XCTFail("Valid release response should report updateAvailable")
            return
        }
        XCTAssertEqual(info.version, SemanticVersion.parse("4.1.0"))
        XCTAssertEqual(successTransport.sentRequests.count, 1)
        XCTAssertEqual(successTransport.sentRequests.first?.url, UpdateCheckerConstants.latestReleaseURL)

        let upToDateRelease = releaseData(tag: "v4.0.0", assets: [])
        let upToDateCore = UpdateCheckerCore(
            transport: FakeUpdateTransport(response: .success(UpdateHTTPResponse(data: upToDateRelease, statusCode: 200))),
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let upToDate = await upToDateCore.check()
        XCTAssertEqual(upToDate, .upToDate)

        let notFoundCore = UpdateCheckerCore(
            transport: FakeUpdateTransport(response: .success(UpdateHTTPResponse(statusCode: 404))),
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let notFound = await notFoundCore.check()
        XCTAssertEqual(notFound, .failed(message: UpdateMessages.notFound))

        let offlineCore = UpdateCheckerCore(
            transport: FakeUpdateTransport(response: .failure(URLError(.notConnectedToInternet))),
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let offline = await offlineCore.check()
        XCTAssertEqual(offline, .failed(message: UpdateMessages.networkUnavailable))

        let cancelledCore = UpdateCheckerCore(
            transport: FakeUpdateTransport(response: .failure(CancellationError())),
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let cancelled = await cancelledCore.check()
        XCTAssertEqual(cancelled, .idle)

        let oversizedCore = UpdateCheckerCore(
            transport: FakeUpdateTransport(response: .success(UpdateHTTPResponse(
                data: Data(repeating: 0x20, count: UpdateCheckerConstants.maxReleaseJSONBytes + 1),
                statusCode: 200
            ))),
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let oversized = await oversizedCore.check()
        XCTAssertEqual(oversized, .failed(message: UpdateMessages.invalidResponse))

        let unknownVersionTransport = FakeUpdateTransport(response: .success(UpdateHTTPResponse(data: validRelease, statusCode: 200)))
        let unknownVersionCore = UpdateCheckerCore(
            transport: unknownVersionTransport,
            currentVersion: nil,
            downloadDirectory: FileManager.default.temporaryDirectory,
            log: { _, _ in }
        )
        let unknownVersion = await unknownVersionCore.check()
        XCTAssertEqual(unknownVersion, .failed(message: UpdateMessages.currentVersionUnknown))
        XCTAssertTrue(unknownVersionTransport.sentRequests.isEmpty)

        let packageURL = URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/Apfelbindung-4.1.0.pkg")!
        func makeInfo(package: GitHubReleaseAsset?, checksum: GitHubReleaseAsset? = nil) -> UpdateInfo {
            UpdateInfo(
                version: SemanticVersion.parse("4.1.0")!,
                tagName: "v4.1.0",
                htmlURL: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.1.0")!,
                body: "",
                publishedAt: nil,
                packageAsset: package,
                checksumAsset: checksum
            )
        }
        let missingPackage = await core.download(info: makeInfo(package: nil))
        XCTAssertEqual(missingPackage, .failed(message: UpdateMessages.missingPackage))
        let insecurePackage = await core.download(info: makeInfo(package: makeAsset("a.pkg", url: "http://example.com/a.pkg")))
        XCTAssertEqual(insecurePackage, .failed(message: UpdateMessages.invalidURL))
        let hugePackage = await core.download(info: makeInfo(package: makeAsset("a.pkg", url: packageURL.absoluteString, size: UpdateCheckerConstants.maxPackageBytes + 1)))
        XCTAssertEqual(hugePackage, .failed(message: UpdateMessages.packageTooLarge))
        let badNamePackage = await core.download(info: makeInfo(package: makeAsset("../a.pkg", url: packageURL.absoluteString, size: 10)))
        XCTAssertEqual(badNamePackage, .failed(message: UpdateMessages.invalidPackageName))

        let checksumAsset = makeAsset(
            "Apfelbindung-4.1.0.pkg.sha256",
            url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/Apfelbindung-4.1.0.pkg.sha256",
            size: 80,
            contentType: "text/plain"
        )
        let missingChecksum = await core.download(info: makeInfo(package: makeAsset("Apfelbindung-4.1.0.pkg", url: packageURL.absoluteString, size: 10), checksum: nil))
        XCTAssertEqual(missingChecksum, .failed(message: UpdateMessages.checksumRequired))
        let untrustedPackage = await core.download(info: makeInfo(
            package: makeAsset("Apfelbindung-4.1.0.pkg", url: "https://example.com/Apfelbindung-4.1.0.pkg", size: 10),
            checksum: checksumAsset
        ))
        XCTAssertEqual(untrustedPackage, .failed(message: UpdateMessages.untrustedURL))
        let untrustedChecksum = await core.download(info: makeInfo(
            package: makeAsset("Apfelbindung-4.1.0.pkg", url: packageURL.absoluteString, size: 10),
            checksum: makeAsset("Apfelbindung-4.1.0.pkg.sha256", url: "https://example.com/Apfelbindung-4.1.0.pkg.sha256")
        ))
        XCTAssertEqual(untrustedChecksum, .failed(message: UpdateMessages.untrustedURL))

        let handoff = UpdateInstallHandoff.defaultDownloadDirectory()
        XCTAssertTrue(handoff.isFileURL)
        let handoffDirectory = try makeTestTempDirectory("update-handoff-tests")
        defer { try? FileManager.default.removeItem(at: handoffDirectory) }
        let packageFile = handoffDirectory.appendingPathComponent("Apfelbindung-4.1.0.pkg")
        let nestedDirectory = handoffDirectory.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDirectory, withIntermediateDirectories: true)
        let nestedPackage = nestedDirectory.appendingPathComponent("Apfelbindung-4.1.0.pkg")
        let textFile = handoffDirectory.appendingPathComponent("notes.txt")
        try Data("pkg".utf8).write(to: packageFile)
        try Data("pkg".utf8).write(to: nestedPackage)
        try Data("notes".utf8).write(to: textFile)
        let siblingFile = handoffDirectory.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).pkg")
        try Data("pkg".utf8).write(to: siblingFile)
        defer { try? FileManager.default.removeItem(at: siblingFile) }
        XCTAssertTrue(UpdateInstallHandoff.isDownloadedPackage(packageFile, within: handoffDirectory))
        XCTAssertTrue(UpdateInstallHandoff.isDownloadedPackage(nestedPackage, within: handoffDirectory))
        XCTAssertFalse(UpdateInstallHandoff.isDownloadedPackage(siblingFile, within: handoffDirectory))
        XCTAssertFalse(UpdateInstallHandoff.isDownloadedPackage(textFile, within: handoffDirectory))
        XCTAssertFalse(UpdateInstallHandoff.isDownloadedPackage(handoffDirectory.appendingPathComponent("missing.pkg"), within: handoffDirectory))
        XCTAssertFalse(UpdateInstallHandoff.isDownloadedPackage(URL(fileURLWithPath: "/tmp/evil.dmg"), within: handoffDirectory))
        XCTAssertFalse(UpdateInstallHandoff.isDownloadedPackage(handoffDirectory.appendingPathComponent("../outside.pkg"), within: handoffDirectory))
        XCTAssertTrue(UpdateInstallHandoff.canOpenInstaller(at: packageFile, within: handoffDirectory, verified: true))
        XCTAssertFalse(UpdateInstallHandoff.canOpenInstaller(at: packageFile, within: handoffDirectory, verified: false))
        XCTAssertFalse(UpdateInstallHandoff.canOpenInstaller(at: siblingFile, within: handoffDirectory, verified: true))
    }

    @MainActor
    func testUnverifiedInstallerHandoffIsRefused() throws {
        let directory = try makeTestTempDirectory("update-unverified-handoff")
        defer { try? FileManager.default.removeItem(at: directory) }
        let package = directory.appendingPathComponent("Apfelbindung-4.1.0.pkg")
        try Data("pkg".utf8).write(to: package)
        XCTAssertFalse(UpdateInstallHandoff.openInstaller(at: package, within: directory, verified: false))
        XCTAssertFalse(UpdateInstallHandoff.canOpenInstaller(at: package, within: directory, verified: false))
    }

    @MainActor
    func testDownloadChecksumRequirementSizeLimitAndVerification() async throws {
        let directory = try makeTestTempDirectory("update-download-tests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let packageName = "Apfelbindung-4.1.0.pkg"
        let payload = Data("abc".utf8)
        let expectedHash = UpdateSHA256Hasher.hash(data: payload)
        let packageAsset = makeAsset(
            packageName,
            url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/\(packageName)",
            size: Int64(payload.count)
        )
        let checksumAsset = makeAsset(
            "\(packageName).sha256",
            url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.1.0/\(packageName).sha256",
            size: 80,
            contentType: "text/plain"
        )
        func info(_ package: GitHubReleaseAsset?, _ checksum: GitHubReleaseAsset?) -> UpdateInfo {
            UpdateInfo(
                version: SemanticVersion.parse("4.1.0")!,
                tagName: "v4.1.0",
                htmlURL: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.1.0")!,
                body: "",
                publishedAt: nil,
                packageAsset: package,
                checksumAsset: checksum
            )
        }

        let missingChecksumTransport = WritingUpdateTransport(
            sendResponse: .success(UpdateHTTPResponse(data: Data(), statusCode: 200)),
            downloadPayload: payload
        )
        let missingChecksumCore = UpdateCheckerCore(
            transport: missingChecksumTransport,
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: directory,
            log: { _, _ in }
        )
        let missingState = await missingChecksumCore.download(info: info(packageAsset, nil))
        XCTAssertEqual(missingState, .failed(message: UpdateMessages.checksumRequired))
        XCTAssertEqual(missingChecksumTransport.downloadCount, 0)
        XCTAssertEqual(missingChecksumTransport.sendCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(packageName).path))

        let verifiedTransport = WritingUpdateTransport(
            sendResponse: .success(UpdateHTTPResponse(
                data: Data("\(expectedHash)  \(packageName)\n".utf8),
                statusCode: 200
            )),
            downloadPayload: payload
        )
        let verifiedCore = UpdateCheckerCore(
            transport: verifiedTransport,
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: directory,
            log: { _, _ in }
        )
        let verifiedState = await verifiedCore.download(info: info(packageAsset, checksumAsset))
        guard case .downloaded(let result) = verifiedState else {
            XCTFail("Verified download should succeed, got \(verifiedState)")
            return
        }
        XCTAssertTrue(result.verified)
        XCTAssertEqual(result.sha256, expectedHash)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.fileURL.path))

        let oversizedDirectory = try makeTestTempDirectory("update-oversized-tests")
        defer { try? FileManager.default.removeItem(at: oversizedDirectory) }
        let oversizedTransport = WritingUpdateTransport(
            sendResponse: .success(UpdateHTTPResponse(data: Data("\(expectedHash)  \(packageName)\n".utf8), statusCode: 200)),
            downloadPayload: payload
        )
        let oversizedCore = UpdateCheckerCore(
            transport: oversizedTransport,
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: oversizedDirectory,
            maxPackageBytes: Int64(payload.count - 1),
            log: { _, _ in }
        )
        let oversizedState = await oversizedCore.download(info: info(packageAsset, checksumAsset))
        XCTAssertEqual(oversizedState, .failed(message: UpdateMessages.packageTooLarge))
        XCTAssertEqual(oversizedTransport.sendCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oversizedDirectory.appendingPathComponent(packageName).path))

        let mismatchTransport = WritingUpdateTransport(
            sendResponse: .success(UpdateHTTPResponse(
                data: Data("\(String(repeating: "b", count: 64))  \(packageName)\n".utf8),
                statusCode: 200
            )),
            downloadPayload: payload
        )
        let mismatchDirectory = try makeTestTempDirectory("update-mismatch-tests")
        defer { try? FileManager.default.removeItem(at: mismatchDirectory) }
        let mismatchCore = UpdateCheckerCore(
            transport: mismatchTransport,
            currentVersion: SemanticVersion.parse("4.0.0"),
            downloadDirectory: mismatchDirectory,
            log: { _, _ in }
        )
        let mismatchState = await mismatchCore.download(info: info(packageAsset, checksumAsset))
        XCTAssertEqual(mismatchState, .failed(message: UpdateMessages.checksumMismatch))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mismatchDirectory.appendingPathComponent(packageName).path))
    }
}

private final class WritingUpdateTransport: UpdateTransport, @unchecked Sendable {
    let sendResponse: Result<UpdateHTTPResponse, Error>
    let downloadPayload: Data
    private let lock = NSLock()
    private(set) var sendCount = 0
    private(set) var downloadCount = 0

    init(sendResponse: Result<UpdateHTTPResponse, Error>, downloadPayload: Data) {
        self.sendResponse = sendResponse
        self.downloadPayload = downloadPayload
    }

    func send(_ request: URLRequest) async throws -> UpdateHTTPResponse {
        lock.lock()
        sendCount += 1
        lock.unlock()
        return try sendResponse.get()
    }

    func download(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> UpdateHTTPResponse {
        lock.lock()
        downloadCount += 1
        lock.unlock()
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try downloadPayload.write(to: destination, options: .atomic)
        onProgress(Int64(downloadPayload.count), Int64(downloadPayload.count))
        return UpdateHTTPResponse(statusCode: 200, headers: [:], expectedContentLength: Int64(downloadPayload.count))
    }
}
