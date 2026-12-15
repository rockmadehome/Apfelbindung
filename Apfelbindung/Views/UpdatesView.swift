import SwiftUI
import AppKit

struct UpdatesPanelView: View {
    @StateObject private var updater = UpdateChecker()
    @State private var lastCheckedAt: Date?
    @State private var actionError: String?

    private var currentVersionText: String {
        updater.currentVersion?.description ?? bundleShortVersion()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CardView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Updates")
                                    .font(.system(size: 15, weight: .bold))
                                Text(String(format: String(localized: "Apfelbindung %@ · GitHub Releases API · no third-party dependencies"), currentVersionText))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            stateBadge
                        }

                        checkStateContent

                        if let lastCheckedAt {
                            Text(String(format: String(localized: "Last check: %@"), localizedRelativeDate(lastCheckedAt)))
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }

                        if let actionError {
                            Text(actionError)
                                .font(.system(size: 10))
                                .foregroundStyle(AppTheme.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text("Checks run only when you press Check Now. The app contacts the GitHub Releases API; downloads are restricted to GitHub release hosts and require a published SHA-256 checksum before the package can be opened in macOS Installer. Network, rate-limit, and invalid responses are reported here without blocking the app.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if case .updateAvailable(let info) = updater.state {
                    availableUpdateCard(info)
                }

                downloadCard

                BannerView(
                    icon: "info.circle",
                    title: String(localized: "Installation flow"),
                    message: String(localized: "Downloaded .pkg installers open through macOS Installer. A release must publish a SHA-256 checksum; Apfelbindung verifies it before download completes and removes mismatched or unverified packages, so Open Installer stays disabled unless verification succeeded."),
                    tint: AppTheme.green
                )
            }
            .padding(16)
        }
    }

    private var stateBadge: some View {
        Group {
            switch updater.state {
            case .idle:
                StatusBadge(text: String(localized: "Not checked"), color: .secondary)
            case .checking:
                StatusBadge(text: String(localized: "Checking…"), color: AppTheme.amber)
            case .upToDate:
                StatusBadge(text: String(localized: "Up to date"), color: .green)
            case .updateAvailable:
                StatusBadge(text: String(localized: "Update available"), color: AppTheme.green)
            case .failed:
                StatusBadge(text: String(localized: "Error"), color: AppTheme.danger)
            }
        }
    }

    @ViewBuilder
    private var checkStateContent: some View {
        switch updater.state {
        case .idle:
            HStack(spacing: 8) {
                Text("Check GitHub Releases for a newer version.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Check Now") { checkNow() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.green)
            }
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { updater.cancelCheck() }
                    .controlSize(.small)
            }
        case .upToDate:
            HStack(spacing: 8) {
                Label("You are running the latest version.", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
                Spacer()
                Button("Check Again") { checkNow() }
                    .controlSize(.small)
            }
        case .updateAvailable(let info):
            HStack(spacing: 8) {
                Text(String(format: String(localized: "Version %@ is available (current %@)."), info.version.description, currentVersionText))
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Button("Check Again") { checkNow() }
                    .controlSize(.small)
            }
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Try Again") { checkNow() }
                    .controlSize(.small)
            }
        }
    }

    private func availableUpdateCard(_ info: UpdateInfo) -> some View {
        CardView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: String(localized: "Apfelbindung %@"), info.version.description))
                            .font(.system(size: 13, weight: .semibold))
                        if let publishedAt = info.publishedAt {
                            Text(String(format: String(localized: "Published %@"), localizedDate(publishedAt)))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Open Release Page") {
                        NSWorkspace.shared.open(info.htmlURL)
                    }
                    .controlSize(.small)
                }

                if !info.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ScrollView {
                        Text(info.body)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.softBackground))
                }

                if info.packageAvailable {
                    HStack(spacing: 8) {
                        Label(String(format: String(localized: "macOS .pkg installer available (%@)"), info.packageAsset.map { formatByteCount($0.size) } ?? ""), systemImage: "shippingbox")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if info.checksumAsset != nil {
                            StatusBadge(text: String(localized: "SHA-256 published"), color: .green)
                        } else {
                            StatusBadge(text: String(localized: "No checksum published"), color: AppTheme.amber)
                        }
                    }
                } else {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "No installer asset"),
                        message: String(format: String(localized: "%@ You can open the release page to inspect available assets."), UpdateMessages.missingPackage),
                        tint: AppTheme.amber
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var downloadCard: some View {
        if case .updateAvailable = updater.state {
            CardView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Download & install")
                        .font(.system(size: 13, weight: .semibold))

                    switch updater.downloadState {
                    case .idle:
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Download the .pkg installer for the new version.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                if updater.availableUpdate?.packageAvailable == true,
                                   updater.availableUpdate?.checksumAsset == nil {
                                    Text(UpdateMessages.checksumRequired)
                                        .font(.system(size: 10))
                                        .foregroundStyle(AppTheme.amber)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            if updater.availableUpdate?.packageAvailable == true {
                                Button("Download Update") { downloadNow() }
                                    .controlSize(.small)
                                    .buttonStyle(.borderedProminent)
                                    .tint(AppTheme.green)
                                    .disabled(updater.availableUpdate?.checksumAsset == nil)
                            }
                        }
                    case .downloading(let progress):
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                if progress.isIndeterminate {
                                    ProgressView().controlSize(.small)
                                }
                                Text(progress.isIndeterminate
                                     ? String(format: String(localized: "Downloading… %@"), formatByteCount(progress.receivedBytes))
                                     : String(format: String(localized: "Downloading… %lld%%"), Int((progress.fractionCompleted * 100).rounded())))
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                                if !progress.isIndeterminate {
                                    Text(String(format: "%@ / %@", formatByteCount(progress.receivedBytes), formatByteCount(progress.expectedBytes)))
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Button("Cancel") { updater.cancelDownload() }
                                    .controlSize(.small)
                            }
                            if !progress.isIndeterminate {
                                ProgressView(value: progress.fractionCompleted)
                                    .tint(AppTheme.green)
                            }
                        }
                    case .downloaded(let result):
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text(result.packageName)
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                StatusBadge(
                                    text: result.verified ? String(localized: "SHA-256 verified") : String(localized: "Checksum not available"),
                                    color: result.verified ? .green : AppTheme.amber
                                )
                            }
                            if let sha = result.sha256, !sha.isEmpty {
                                Text(String(format: String(localized: "SHA-256: %@"), sha))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            }
                            Text("Open the installer with macOS Installer, then follow the on-screen upgrade steps and relaunch Apfelbindung.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button("Open Installer") {
                                    if !updater.openDownloadedInstaller() {
                                        actionError = result.verified
                                            ? String(localized: "Could not open the downloaded installer package.")
                                            : UpdateMessages.checksumRequired
                                    } else {
                                        actionError = nil
                                    }
                                }
                                .controlSize(.small)
                                .buttonStyle(.borderedProminent)
                                .tint(AppTheme.green)
                                .disabled(!result.verified)
                                Button("Reveal in Finder") {
                                    if !updater.revealDownloadedInstaller() {
                                        actionError = String(localized: "Could not reveal the downloaded package in Finder.")
                                    } else {
                                        actionError = nil
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: 6) {
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.danger)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Retry Download") { downloadNow() }
                                .controlSize(.small)
                        }
                    case .cancelled:
                        HStack {
                            Text(UpdateMessages.cancelled)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Download Again") { downloadNow() }
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func checkNow() {
        actionError = nil
        Task {
            await updater.checkForUpdates()
            lastCheckedAt = Date()
        }
    }

    private func downloadNow() {
        actionError = nil
        Task { await updater.downloadAvailableUpdate() }
    }
}
