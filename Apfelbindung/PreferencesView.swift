import SwiftUI

struct PreferencesView: View {
    var embedded: Bool = false
    @ObservedObject var localization = LocalizationManager.shared
    @State private var selectedCategory: PreferencesCategory = .general

    var body: some View {
        VStack(spacing: 0) {
            PreferencesCategoryBar(selection: $selectedCategory)
            Divider()
            categoryContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(
            minWidth: embedded ? 520 : 700,
            minHeight: embedded ? 400 : 500
        )
        .tint(AppTheme.green)
        .environment(\.locale, localization.locale)
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch selectedCategory {
        case .general: GeneralTab()
        case .devices: DevicesTab()
        case .plugins: PluginsTab()
        case .permissions: PermissionsTab()
        case .updates: UpdatesTab()
        case .privacy: PrivacyTab()
        case .about: AboutTab()
        }
    }
}

/// Custom top category bar. SwiftUI's TabView top-tab style clips/breaks when
/// localized tab titles grow or change script (observed in zh-Hans). This bar
/// wraps categories onto multiple rows and always keeps every category
/// visible and switchable at embedded and standalone sizes.
struct PreferencesCategoryBar: View {
    @Binding var selection: PreferencesCategory
    @ObservedObject var localization = LocalizationManager.shared

    var body: some View {
        PreferencesFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(PreferencesCategory.allCases) { category in
                let title = localization.localizedString(forKey: category.titleKey)
                let isSelected = selection == category
                Button {
                    selection = category
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: category.systemImage)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .accessibilityHidden(true)
                        Text(verbatim: title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(isSelected ? AppTheme.green : Color.primary.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityIdentifier(category.accessibilityIdentifier)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Wrapping horizontal layout used by the Preferences category bar so long
/// localized labels (de/fr/es) and CJK labels never overflow or disappear.
struct PreferencesFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let width = maxWidth.isFinite ? min(size.width, maxWidth) : size.width
            if x > 0 && x + width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += width + spacing
            widestRow = max(widestRow, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        let height = subviews.isEmpty ? 0 : y + rowHeight
        return CGSize(width: proposal.width ?? widestRow, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let width = min(size.width, maxWidth)
            if x > 0 && x + width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: size.height)
            )
            x += width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct PermissionsTab: View {
    var body: some View {
        PermissionsPanelView()
    }
}

struct UpdatesTab: View {
    var body: some View {
        UpdatesPanelView()
    }
}

struct PrivacyTab: View {
    var body: some View {
        PrivacyPanelView()
    }
}

// MARK: - General

struct GeneralTab: View {
    @ObservedObject var config = Config.shared
    @ObservedObject var localization = LocalizationManager.shared
    @FocusState private var nameFieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Identity") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Device Name")
                                .frame(width: 100, alignment: .trailing)
                            TextField("", text: $config.deviceName)
                                .textFieldStyle(.roundedBorder)
                                .focused($nameFieldFocused)
                                .onSubmit { config.save(); nameFieldFocused = false }
                        }
                        HStack {
                            Text("Device ID")
                                .frame(width: 100, alignment: .trailing)
                            Text(config.deviceId)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Startup") {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Launch Apfelbindung at login", isOn: $config.autoStart)
                            .toggleStyle(.checkbox)
                    }
                    .padding(6)
                }

                GroupBox("Settings") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "globe")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(localization.languageLabel)
                                .frame(width: 100, alignment: .trailing)
                            Picker(localization.languageLabel, selection: $localization.selection) {
                                ForEach(AppLanguage.allCases, id: \.self) { language in
                                    Text(localization.displayName(for: language))
                                        .tag(language)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                            .accessibilityLabel(localization.languageLabel)
                            Spacer()
                        }
                    }
                    .padding(6)
                }

                GroupBox("File Transfer") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Save files to")
                                .frame(width: 100, alignment: .trailing)
                            Text(config.downloadDirectory)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Choose…") {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.allowsMultipleSelection = false
                                panel.directoryURL = URL(fileURLWithPath: config.downloadDirectory)
                                if panel.runModal() == .OK, let url = panel.url {
                                    config.downloadDirectory = url.path
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                Spacer(minLength: 0)
            }
            .padding()
        }
        .onAppear { DispatchQueue.main.async { nameFieldFocused = false } }
    }
}

// MARK: - Devices

private enum ConnectState: Equatable {
    case idle
    case connecting
    case connected(String) // device name
    case failed
}

struct DevicesTab: View {
    @ObservedObject var config = Config.shared
    @ObservedObject var manager = DeviceManager.shared
    @State private var connectIP = ""
    @State private var rememberIP = false
    @State private var rememberStatus = ""

    private var trimmedIP: String {
        connectIP.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Real state published by DeviceManager (A6) — no 10s timer, no manual polling.
    private var connectState: ConnectState {
        guard !trimmedIP.isEmpty else { return .idle }
        switch manager.directConnectStatus {
        case .connecting(let host) where host == trimmedIP:
            return .connecting
        case .connected(let host, let name) where host == trimmedIP:
            return .connected(name)
        case .failed(let host) where host == trimmedIP:
            return .failed
        default:
            return .idle
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Connect by IP") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Enter your phone's IP address to connect directly.\nUseful for Tailscale or when WiFi discovery doesn't work.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            TextField("IP address (e.g. 100.100.10.43)", text: $connectIP)
                                .textFieldStyle(.roundedBorder)
                                .disabled(connectState == .connecting)
                                .onSubmit { connectNow() }

                            switch connectState {
                            case .idle, .failed:
                                Button("Connect") { connectNow() }
                                    .controlSize(.small)
                                    .disabled(connectIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            case .connecting:
                                HStack(spacing: 4) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .scaleEffect(0.7)
                                    Text("Connecting...")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                .frame(width: 100)
                            case .connected(let name):
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                        .font(.system(size: 12))
                                    Text(name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.green)
                                        .lineLimit(1)
                                }
                            }
                        }

                        if connectState == .failed {
                            Text(String(format: String(localized: "Could not reach %@. Check the IP and ensure KDE Connect is running on the phone."), trimmedIP))
                                .font(.system(size: 10))
                                .foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Toggle("Remember this IP and connect automatically", isOn: $rememberIP)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                            .disabled(connectIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(connectIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                            .onChange(of: rememberIP) { _, on in
                                let trimmed = connectIP.trimmingCharacters(in: .whitespacesAndNewlines)
                                if on && !trimmed.isEmpty {
                                    config.tailscaleIP = trimmed
                                    rememberStatus = String(localized: "Saved")
                                } else {
                                    rememberIP = false
                                    config.tailscaleIP = ""
                                    rememberStatus = on ? "" : String(localized: "Auto-connect disabled")
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { rememberStatus = "" }
                            }
                            .onChange(of: connectIP) { _, newValue in
                                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rememberIP {
                                    rememberIP = false
                                    config.tailscaleIP = ""
                                }
                            }

                        if !rememberStatus.isEmpty {
                            Text(rememberStatus)
                                .font(.system(size: 10))
                                .foregroundColor(.green)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Paired Devices") {
                    let pairedDevices = manager.devices.values.filter { Config.shared.isPaired(deviceId: $0.id) }.sorted { $0.name < $1.name }
                    if pairedDevices.isEmpty {
                        HStack {
                            Spacer()
                            Text("No paired devices")
                                .foregroundColor(.secondary)
                                .padding(.vertical, 12)
                            Spacer()
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(pairedDevices), id: \.id) { device in
                                HStack {
                                    Image(systemName: iconForDeviceType(device.type))
                                        .foregroundColor(AppTheme.green)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(device.name)
                                            .font(.system(size: 13, weight: .medium))
                                        Text(device.connectionState == .paired ? String(localized: "Connected") : String(localized: "Disconnected"))
                                            .font(.caption)
                                            .foregroundColor(device.connectionState == .paired ? .green : .secondary)
                                    }
                                    Spacer()
                                    if manager.selectedDevice?.id == device.id {
                                        StatusBadge(text: String(localized: "Selected"), color: AppTheme.green)
                                    } else {
                                        Button("Select") {
                                            manager.selectDevice(device.id)
                                        }
                                        .controlSize(.small)
                                    }
                                    Button("Unpair") {
                                        manager.unpair(deviceId: device.id)
                                    }
                                    .foregroundColor(.red)
                                    .controlSize(.small)
                                }
                                .padding(.vertical, 4)
                                .padding(.horizontal, 6)
                            }
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding()
        }
        .onAppear {
            if !config.tailscaleIP.isEmpty {
                connectIP = config.tailscaleIP
                rememberIP = true
            }
        }
    }

    private func connectNow() {
        let trimmed = trimmedIP
        guard !trimmed.isEmpty else { return }
        manager.connectToDirectIP(trimmed)
    }
}

// MARK: - Plugins

struct PluginsTab: View {
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var config = Config.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SelectedDevicePicker()
                Spacer()
                if let device = manager.selectedDevice {
                    StatusBadge(
                        text: connectionStateLabel(for: device),
                        color: connectionStateColor(for: device)
                    )
                }
            }

            if let device = manager.selectedDevice {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if device.connectionState != .paired && !Config.shared.isPaired(deviceId: device.id) {
                            BannerView(
                                icon: "info.circle",
                                title: String(localized: "Device not paired"),
                                message: String(format: String(localized: "Plugin toggles are saved for %@. Pair the device to apply them at runtime."), device.name),
                                tint: AppTheme.amber
                            )
                        }
                        PluginListView(device: device)
                        SendNotificationsPanelView(device: device)
                    }
                    .padding(.bottom, 10)
                }
            } else {
                EmptyStatePane(
                    icon: "puzzlepiece",
                    title: String(localized: "No device selected"),
                    message: String(localized: "Pair a device to configure plugins per device.")
                )
            }
        }
        .padding(14)
    }
}

// MARK: - About

struct AboutTab: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image("AboutIcon")
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                Text("Apfelbindung")
                    .font(.title.bold())
                Text(String(format: String(localized: "Version %@"), bundleShortVersion()))
                    .foregroundColor(.secondary)
                Text("A native macOS KDE Connect client")
                    .foregroundColor(.secondary)
                Text(String(format: String(localized: "Copyright © %@ Eduardo Grendi Molina"), String(Calendar.current.component(.year, from: Date()))))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("Fork of KonnectMac by Aryaraj Singh")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Divider().frame(width: 200)

                VStack(spacing: 4) {
                    Text("Protocol v8 • KDE Connect compatible")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("No third-party dependencies • GPL v3")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(String(format: String(localized: "© %@ Aryaraj Singh (original project)"), String(Calendar.current.component(.year, from: Date()))))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 4)
                }

                Divider().frame(width: 200)

                HStack(spacing: 16) {
                    Button(action: {
                        NSWorkspace.shared.open(URL(string: "https://github.com/rockmadehome/Apfelbindung")!)
                    }) {
                        Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(.link)

                    Button(action: {
                        NSWorkspace.shared.open(URL(string: "https://github.com/aryarajsingh/KonnectMac")!)
                    }) {
                        Label("Original project", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.link)
                }
                .font(.system(size: 12))
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
    }
}
