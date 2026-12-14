import SwiftUI

struct PrivacyPanelView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Privacy")
                        .font(.system(size: 16, weight: .bold))
                    Text("Privacy-safe status of how Apfelbindung handles your data.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                CardView {
                    VStack(alignment: .leading, spacing: 10) {
                        privacyRow(
                            icon: "antenna.radiowaves.left.and.right",
                            title: String(localized: "Local network only"),
                            detail: String(localized: "Device traffic uses your LAN or Tailscale. There is no Apfelbindung cloud service.")
                        )
                        Divider()
                        privacyRow(
                            icon: "chart.bar.xaxis",
                            title: String(localized: "No telemetry or crash reporting"),
                            detail: String(localized: "Apfelbindung does not include analytics, telemetry, or automatic crash uploads.")
                        )
                        Divider()
                        privacyRow(
                            icon: "externaldrive",
                            title: String(localized: "Local data"),
                            detail: String(localized: "Device identity, paired certificates, SMS cache, notification state, run commands, and settings stay on this Mac.")
                        )
                        Divider()
                        privacyRow(
                            icon: "doc.text.magnifyingglass",
                            title: String(localized: "Redacted logs"),
                            detail: String(localized: "Logs omit OTP codes, SMS and notification text, contact names and phone numbers, clipboard content, and secrets.")
                        )
                        Divider()
                        privacyRow(
                            icon: "arrow.triangle.2.circlepath",
                            title: String(localized: "Updates on demand"),
                            detail: String(localized: "The GitHub Releases API is contacted only when you press Check Now in the Updates panel. No release or token is embedded in the app.")
                        )
                        Divider()
                        privacyRow(
                            icon: "lock.shield",
                            title: String(localized: "Pairing and transfers"),
                            detail: String(localized: "Paired devices are pinned by certificate; file transfers use the TLS payload channel and never run through a shell.")
                        )
                    }
                }

                Text("Optional permissions (Accessibility, Input Monitoring, Contacts, Screen Recording) are only requested from a user-initiated action and can be denied while the rest of the app keeps working.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private func privacyRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(AppTheme.green)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
