import SwiftUI
import AppKit

struct DeviceOverviewView: View {
    @ObservedObject var device: Device

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DeviceOverviewHeader(device: device)
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 14) {
                    MacMediaCard(device: device)
                    PhoneMediaCard(device: device)
                }
                DeviceVolumeCard(device: device)
                DeviceQuickActionsCard(device: device)
                DevicePluginsOverviewCard(device: device)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(AppTheme.green)
    }
}

// MARK: - Header & connectivity chip

private struct DeviceOverviewHeader: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: iconForDeviceType(device.type))
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.green)
                Circle()
                    .fill(connectionStateColor(for: device))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 21, weight: .bold))
                    .lineLimit(1)
                Text(String(format: String(localized: "%@ · %@ · protocol v8"), device.type.capitalized, connectionStateLabel(for: device)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 6) {
                    StatusPill(icon: "circle.fill", text: device.connectionState == .paired ? String(localized: "Connected") : connectionStateLabel(for: device), color: connectionStateColor(for: device))
                    if device.batteryLevel >= 0 {
                        StatusPill(
                            icon: batterySymbolName(level: device.batteryLevel, charging: device.batteryCharging),
                            text: String(format: "%lld%%%@", min(max(device.batteryLevel, 0), 100), device.batteryCharging ? " ⚡" : ""),
                            color: .secondary
                        )
                    }
                }
                ConnectivityChip(device: device)
            }
        }
    }
}

private struct ConnectivityChip: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if let plugin = device.plugins["connectivity-report"] as? ConnectivityReportPlugin {
            ConnectivityChipObserved(plugin: plugin)
        } else {
            StatusPill(icon: "wifi.slash", text: String(localized: "Connectivity unknown"), color: .secondary)
        }
    }
}

private struct ConnectivityChipObserved: View {
    @ObservedObject var plugin: ConnectivityReportPlugin

    private var hasData: Bool { plugin.networkType != nil || plugin.signalStrength != nil }

    var body: some View {
        if hasData {
            HStack(spacing: 5) {
                if let strength = plugin.signalStrength {
                    HStack(alignment: .bottom, spacing: 1.5) {
                        ForEach(0..<5, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(index < strength ? AppTheme.green : Color.secondary.opacity(0.25))
                                .frame(width: 3, height: CGFloat(5 + index * 2))
                        }
                    }
                    .accessibilityHidden(true)
                }
                Text(plugin.networkType ?? String(localized: "Unknown network"))
                    .font(.system(size: 11, weight: .medium))
                if let strength = plugin.signalStrength {
                    Text(String(format: "%lld/5", strength))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .accessibilityLabel(Text(String(format: String(localized: "Connectivity %@, signal %@"), plugin.networkType ?? String(localized: "unknown network"), plugin.signalStrength.map { String(format: String(localized: "%lld of 5"), $0) } ?? String(localized: "unknown"))))
        } else {
            StatusPill(icon: "wifi.slash", text: String(localized: "Connectivity unknown"), color: .secondary)
        }
    }
}

// MARK: - Media cards

private struct PluginDisabledCard: View {
    let title: String
    let message: String

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct MacMediaCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("mpriscontrol") {
            UnsupportedFeatureCard(
                title: String(localized: "Playing now · Mac"),
                message: device.unsupportedFeatureMessage
            )
        } else if let plugin = device.plugins["mpriscontrol"] as? MediaControlPlugin {
            MacMediaContent(plugin: plugin, device: device)
        } else {
            PluginDisabledCard(
                title: String(localized: "Playing now · Mac"),
                message: String(format: String(localized: "Media Control is disabled for %@. Enable it in the plugin list to show Mac now-playing and controls."), device.name)
            )
        }
    }
}

private struct MacMediaContent: View {
    @ObservedObject var plugin: MediaControlPlugin
    @ObservedObject var device: Device
    @State private var actionError: String?

    private var unavailableReason: String? {
        if case .unavailable(let reason) = plugin.availability { return reason }
        return nil
    }

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Playing now · Mac")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Mac media control (MPRIS)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(text: plugin.isAvailable ? String(localized: "MediaRemote") : String(localized: "Unavailable"), color: plugin.isAvailable ? .green : AppTheme.amber)
                }

                if !plugin.isAvailable {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "MediaRemote unavailable"),
                        message: unavailableReason ?? String(localized: "MediaRemote is not available on this system. Playback state and controls are disabled."),
                        tint: AppTheme.amber
                    )
                } else if let info = plugin.nowPlaying, !info.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(AppTheme.greenSoft)
                            Image(systemName: info.isPlaying ? "music.note" : "pause.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(AppTheme.green)
                        }
                        .frame(width: 46, height: 46)
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.title?.isEmpty == false ? info.title! : String(localized: "Unknown title"))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text([info.artist, info.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let position = info.positionSeconds, let duration = info.durationSeconds, duration > 0 {
                                ProgressView(value: min(max(position / duration, 0), 1))
                                    .tint(AppTheme.green)
                                    .padding(.top, 4)
                                HStack {
                                    Text(formatMediaTime(position))
                                    Spacer()
                                    Text(formatMediaTime(duration))
                                }
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer(minLength: 4)
                    }

                    HStack(spacing: 6) {
                        TransportButton(systemName: "backward.end.fill", label: String(localized: "Previous track"), action: { send(.previousTrack) })
                        TransportButton(systemName: info.isPlaying ? "pause.fill" : "play.fill", label: info.isPlaying ? String(localized: "Pause") : String(localized: "Play"), prominent: true, action: { send(.togglePlayPause) })
                        TransportButton(systemName: "forward.end.fill", label: String(localized: "Next track"), action: { send(.nextTrack) })
                        TransportButton(systemName: "stop.fill", label: String(localized: "Stop"), action: { send(.stop) })
                        Spacer()
                        if let updated = plugin.lastUpdated {
                            Text(String(format: String(localized: "Updated %@"), localizedRelativeDate(updated)))
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "music.note")
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("No media playing")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Start playback in a Mac app to show it here.")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }

                if let actionError {
                    Text(actionError)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                }
            }
        }
    }

    private func send(_ command: MediaRemoteCommand) {
        if SystemMediaControl.shared.send(command) {
            actionError = nil
        } else {
            actionError = String(localized: "The media command could not be delivered to the Mac player.")
        }
    }
}

private struct PhoneMediaCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("mprisremote") {
            UnsupportedFeatureCard(
                title: String(localized: "Phone player"),
                message: device.unsupportedFeatureMessage
            )
        } else if let plugin = device.plugins["mprisremote"] as? MediaRemotePlugin {
            PhoneMediaContent(plugin: plugin, device: device)
        } else {
            PluginDisabledCard(
                title: String(localized: "Phone player"),
                message: String(format: String(localized: "Media Remote is disabled for %@. Enable it in the plugin list to show and control the phone's media player."), device.name)
            )
        }
    }
}

private struct PhoneMediaContent: View {
    @ObservedObject var plugin: MediaRemotePlugin
    @ObservedObject var device: Device
    @State private var controlError: String?

    private var isOnline: Bool { device.connectionState == .paired }

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Phone player")
                            .font(.system(size: 13, weight: .semibold))
                        Text(String(format: String(localized: "Remote media (mprisremote) · %@"), device.name))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(text: availabilityBadge, color: availabilityColor)
                }

                if let error = plugin.errorDescription {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "Phone media unavailable"),
                        message: error,
                        tint: AppTheme.amber
                    )
                } else if let np = plugin.nowPlaying, !plugin.isEmpty {
                    let selected = plugin.selectedPlayer ?? np.player
                    let hasSelectedPlayer = !(selected ?? "").isEmpty
                    let canPrevious = np.canGoPrevious ?? true
                    let canNext = np.canGoNext ?? true
                    let canPlay = np.canPlay ?? true
                    let canPause = np.canPause ?? true
                    let canStop = np.canStop ?? true
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(AppTheme.greenSoft)
                            Image(systemName: np.isPlaying ? "music.note" : "pause.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(AppTheme.green)
                        }
                        .frame(width: 46, height: 46)
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(np.title?.isEmpty == false ? np.title! : String(localized: "Unknown title"))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text([np.artist, np.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let player = selected, !player.isEmpty {
                                Text(player)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                    }

                    HStack(spacing: 6) {
                        TransportButton(systemName: "backward.end.fill", label: String(localized: "Previous phone track"), disabled: !isOnline || !hasSelectedPlayer || !canPrevious, action: { send(plugin.previous) })
                        TransportButton(systemName: np.isPlaying ? "pause.fill" : "play.fill", label: np.isPlaying ? String(localized: "Pause phone media") : String(localized: "Play phone media"), prominent: true, disabled: !isOnline || !hasSelectedPlayer || !(np.isPlaying ? canPause : canPlay), action: { send(plugin.togglePlayPause) })
                        TransportButton(systemName: "forward.end.fill", label: String(localized: "Next phone track"), disabled: !isOnline || !hasSelectedPlayer || !canNext, action: { send(plugin.next) })
                        TransportButton(systemName: "stop.fill", label: String(localized: "Stop phone media"), disabled: !isOnline || !hasSelectedPlayer || !canStop, action: { send(plugin.stopPlayback) })
                        Spacer()
                        Button("Refresh") {
                            if !plugin.requestState() {
                                controlError = String(format: String(localized: "Could not request media state from %@."), device.name)
                            } else {
                                controlError = nil
                            }
                        }
                        .controlSize(.small)
                        .disabled(!isOnline)
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "music.note.list")
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(plugin.availability == .available && plugin.players.isEmpty ? String(localized: "No active player on the phone") : String(localized: "No player information yet"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("The phone may not support remote media or no media app is active.")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Refresh") {
                            if !plugin.requestState() {
                                controlError = String(format: String(localized: "Could not request media state from %@."), device.name)
                            } else {
                                controlError = nil
                            }
                        }
                        .controlSize(.small)
                        .disabled(!isOnline)
                    }
                    .padding(.vertical, 6)
                }

                if !isOnline {
                    Text(String(format: String(localized: "Connect %@ to control its player."), device.name))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                if let controlError {
                    Text(controlError)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                }
            }
        }
        .onAppear {
            if plugin.isEmpty && isOnline {
                _ = plugin.requestState()
            }
        }
    }

    private var availabilityBadge: String {
        switch plugin.availability {
        case .available: return String(localized: "Available")
        case .unknown: return String(localized: "Waiting")
        case .unavailable: return String(localized: "Unavailable")
        }
    }

    private var availabilityColor: Color {
        switch plugin.availability {
        case .available: return .green
        case .unknown: return .secondary
        case .unavailable: return AppTheme.amber
        }
    }

    private func send(_ action: () -> Bool) {
        if action() {
            controlError = nil
        } else {
            controlError = String(format: String(localized: "Could not send control to %@."), device.name)
        }
    }
}

private func formatMediaTime(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded()))
    let minutes = total / 60
    let remaining = total % 60
    return String(format: "%d:%02d", minutes, remaining)
}

// MARK: - Volume card

private struct DeviceVolumeCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("systemvolume") || !device.isPluginSupported("remotesystemvolume") {
            UnsupportedFeatureCard(
                title: String(localized: "Volume"),
                message: device.unsupportedFeatureMessage
            )
        } else if let systemVolume = device.plugins["systemvolume"] as? SystemVolumePlugin {
            VStack(alignment: .leading, spacing: 12) {
                MacVolumeSection(plugin: systemVolume)
                Divider()
                if !device.isPluginSupported("remotesystemvolume") {
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                } else if let remote = device.plugins["remotesystemvolume"] as? RemoteSystemVolumePlugin {
                    RemoteVolumeSection(plugin: remote, device: device)
                } else {
                    SystemRemoteVolumeSection(plugin: systemVolume, device: device)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(AppTheme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07), lineWidth: 1))
        } else {
            PluginDisabledCard(
                title: String(localized: "Volume"),
                message: String(format: String(localized: "System Volume is disabled for %@. Enable it in the plugin list to control Mac and phone audio."), device.name)
            )
        }
    }
}

private struct MacVolumeSection: View {
    @ObservedObject var plugin: SystemVolumePlugin
    @State private var sliderValue: Double = 0
    @State private var localError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Volume")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Mac speakers (CoreAudio) and phone streams")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(
                    text: plugin.localAvailability.isAvailable ? String(localized: "CoreAudio") : String(localized: "Unavailable"),
                    color: plugin.localAvailability.isAvailable ? .green : AppTheme.amber
                )
            }

            if let sink = plugin.localSink, plugin.localAvailability.isAvailable {
                HStack {
                    Text(sink.description?.isEmpty == false ? sink.description! : String(localized: "Mac speakers"))
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text(String(format: "%lld%%", sink.volume))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $sliderValue, in: 0...100, step: 1, onEditingChanged: { editing in
                    guard !editing else { return }
                    if plugin.setLocalVolume(percent: Int(sliderValue.rounded())) {
                        localError = nil
                    } else {
                        localError = plugin.lastError ?? String(localized: "Could not change Mac volume.")
                        syncSlider()
                    }
                })
                .accessibilityLabel("Mac output volume")

                HStack {
                    Toggle("Mute Mac", isOn: Binding(
                        get: { sink.muted },
                        set: { muted in
                            if plugin.setLocalMuted(muted) {
                                localError = nil
                            } else {
                                localError = plugin.lastError ?? String(localized: "Could not change Mac mute state.")
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Spacer()
                    Button("Refresh") { plugin.refreshLocalState(announceToPhone: false) }
                        .controlSize(.small)
                }
            } else {
                let reason: String = {
                    if case .unavailable(let reason) = plugin.localAvailability { return reason }
                    return String(localized: "No audio output device is available.")
                }()
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Refresh") { plugin.refreshLocalState(announceToPhone: false) }
                    .controlSize(.small)
            }

            if let error = localError ?? plugin.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { syncSlider() }
        .onChange(of: plugin.localSink?.volume) { _, _ in syncSlider() }
    }

    private func syncSlider() {
        if let volume = plugin.localSink?.volume {
            sliderValue = Double(volume)
        }
    }
}

private struct RemoteVolumeSection: View {
    @ObservedObject var plugin: RemoteSystemVolumePlugin
    @ObservedObject var device: Device
    @State private var requestError: String?

    private var isOnline: Bool { device.connectionState == .paired }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Phone streams")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                StatusBadge(text: availabilityText, color: availabilityColor)
                Button("Refresh") {
                    if plugin.requestStreams() {
                        requestError = nil
                    } else {
                        requestError = plugin.errorDescription ?? String(localized: "Could not request phone streams.")
                    }
                }
                .controlSize(.small)
                .disabled(!isOnline)
            }

            if !isOnline {
                Text(String(format: String(localized: "Connect %@ to load its audio streams."), device.name))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if let error = requestError ?? plugin.errorDescription {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if plugin.streams.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plugin.streams.indices, id: \.self) { index in
                    let sink = plugin.streams[index]
                    VolumeStreamRow(
                        sink: sink,
                        onVolume: { plugin.setVolume(name: sink.name, volume: $0) },
                        onMute: { plugin.setMuted(name: sink.name, muted: $0) }
                    )
                }
            }
        }
    }

    private var availabilityText: String {
        switch plugin.availability {
        case .available: return String(localized: "Available")
        case .unknown: return String(localized: "Unknown")
        case .unavailable: return String(localized: "Unavailable")
        }
    }

    private var availabilityColor: Color {
        switch plugin.availability {
        case .available: return .green
        case .unknown: return .secondary
        case .unavailable: return AppTheme.amber
        }
    }

    private var emptyText: String {
        switch plugin.availability {
        case .available: return String(localized: "The phone reports no audio streams.")
        case .unknown: return String(localized: "No stream information yet. Press Refresh.")
        case .unavailable(let reason): return reason
        }
    }
}

private struct SystemRemoteVolumeSection: View {
    @ObservedObject var plugin: SystemVolumePlugin
    @ObservedObject var device: Device
    @State private var requestError: String?

    private var isOnline: Bool { device.connectionState == .paired }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Phone streams")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                StatusBadge(text: availabilityText, color: availabilityColor)
                Button("Refresh") {
                    if plugin.requestRemoteStreams() {
                        requestError = nil
                    } else {
                        requestError = String(localized: "Could not request phone streams.")
                    }
                }
                .controlSize(.small)
                .disabled(!isOnline)
            }

            if !isOnline {
                Text(String(format: String(localized: "Connect %@ to load its audio streams."), device.name))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if let error = requestError ?? plugin.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if plugin.remoteStreams.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plugin.remoteStreams.indices, id: \.self) { index in
                    let sink = plugin.remoteStreams[index]
                    VolumeStreamRow(
                        sink: sink,
                        onVolume: { plugin.setRemoteVolume(name: sink.name, volume: $0) },
                        onMute: { plugin.setRemoteMuted(name: sink.name, muted: $0) }
                    )
                }
            }
        }
    }

    private var availabilityText: String {
        switch plugin.remoteAvailability {
        case .available: return String(localized: "Available")
        case .unknown: return String(localized: "Unknown")
        case .unavailable: return String(localized: "Unavailable")
        }
    }

    private var availabilityColor: Color {
        switch plugin.remoteAvailability {
        case .available: return .green
        case .unknown: return .secondary
        case .unavailable: return AppTheme.amber
        }
    }

    private var emptyText: String {
        switch plugin.remoteAvailability {
        case .available: return String(localized: "The phone reports no audio streams.")
        case .unknown: return String(localized: "No stream information yet. Press Refresh.")
        case .unavailable(let reason): return reason
        }
    }
}

private struct VolumeStreamRow: View {
    let sink: SystemVolumeSink
    let onVolume: (Int) -> Bool
    let onMute: (Bool) -> Bool
    @State private var sliderValue: Double = 0
    @State private var controlError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(sink.description?.isEmpty == false ? sink.description! : sink.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%lld%%", sink.volume))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    if !onMute(!sink.muted) {
                        controlError = String(localized: "Could not change phone stream mute state.")
                    } else {
                        controlError = nil
                    }
                } label: {
                    Image(systemName: sink.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(sink.muted
                    ? String(format: String(localized: "Unmute %@"), sink.name)
                    : String(format: String(localized: "Mute %@"), sink.name)))
            }
            Slider(value: $sliderValue, in: 0...100, step: 1, onEditingChanged: { editing in
                guard !editing else { return }
                if !onVolume(Int(sliderValue.rounded())) {
                    controlError = String(localized: "Could not change phone stream volume.")
                } else {
                    controlError = nil
                }
            })
            .accessibilityLabel(Text(String(format: String(localized: "Volume for %@"), sink.name)))
            if let controlError {
                Text(controlError)
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.danger)
            }
        }
        .onAppear { sliderValue = Double(sink.volume) }
        .onChange(of: sink.volume) { _, newValue in sliderValue = Double(newValue) }
    }
}

// MARK: - Quick actions

private struct DeviceQuickActionsCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: String(localized: "Quick actions"), subtitle: String(format: String(localized: "Actions target %@"), device.name))

                FindPhoneQuickRow(device: device)
                Divider()
                LockPhoneQuickRow(device: device)
                Divider()
                InputSharingQuickRow(device: device)
                Divider()
                SFTPPanelView(device: device, compact: true)
            }
        }
    }
}

private struct FindPhoneQuickRow: View {
    @ObservedObject var device: Device
    @State private var message: String?
    @State private var isError = false

    private var online: Bool { device.connectionState == .paired }
    private var supported: Bool { device.isPluginSupported("findmyphone") }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Find phone")
                        .font(.system(size: 12, weight: .semibold))
                    if !supported {
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                }
                if supported {
                    Text("Makes the phone ring via kdeconnect.findmyphone.request")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                }
                if let message {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(isError ? AppTheme.danger : AppTheme.green)
                }
            }
            Spacer()
            Button("Ring") {
                guard supported else { return }
                guard let plugin = device.plugins["findmyphone"] as? FindMyPhonePlugin else {
                    message = String(localized: "Find My Phone is disabled for this device.")
                    isError = true
                    return
                }
                guard online else {
                    message = String(localized: "Connect this device first.")
                    isError = true
                    return
                }
                plugin.ringPhone()
                message = String(localized: "Ring request sent.")
                isError = false
            }
            .controlSize(.small)
            .disabled(!online || !supported)
        }
        .opacity(supported ? 1 : 0.68)
    }
}

private struct LockPhoneQuickRow: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("lockdevice") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Lock phone")
                            .font(.system(size: 12, weight: .semibold))
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                }
                Spacer()
            }
            .opacity(0.68)
        } else if let plugin = device.plugins["lockdevice"] as? LockDevicePlugin {
            LockPhoneQuickRowObserved(device: device, plugin: plugin)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock phone")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Lock Device plugin is disabled for this device.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }
}

private struct LockPhoneQuickRowObserved: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: LockDevicePlugin
    @State private var message: String?
    @State private var isError = false

    private var online: Bool { device.connectionState == .paired }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Lock phone")
                    .font(.system(size: 12, weight: .semibold))
                Text("Sends kdeconnect.lock.request")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                if let error = plugin.lastErrorDescription {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                } else if let message {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(isError ? AppTheme.danger : AppTheme.green)
                }
            }
            Spacer()
            Button("Lock") {
                if plugin.requestPhoneLock() {
                    message = String(localized: "Lock request sent.")
                    isError = false
                } else {
                    message = online ? String(localized: "Could not send lock request.") : String(localized: "Connect this device first.")
                    isError = true
                }
            }
            .controlSize(.small)
            .disabled(!online)
        }
    }
}

private struct InputSharingQuickRow: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("inputsharing") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Share input")
                            .font(.system(size: 12, weight: .semibold))
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                }
                Spacer()
                Button("Remote Input") { MainWindowState.shared.selectedTab = .remoteInput }
                    .controlSize(.small)
                    .disabled(true)
            }
            .opacity(0.68)
        } else if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
            InputSharingQuickRowObserved(device: device, plugin: plugin)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share input")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Input Sharing plugin is disabled for this device.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remote Input") { MainWindowState.shared.selectedTab = .remoteInput }
                    .controlSize(.small)
            }
        }
    }
}

private struct InputSharingQuickRowObserved: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: InputSharingPlugin

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Share input")
                        .font(.system(size: 12, weight: .semibold))
                    StatusBadge(
                        text: plugin.isSharingEnabled ? (plugin.isCapturing ? String(localized: "Sharing") : String(localized: "Active")) : String(localized: "Off"),
                        color: plugin.isSharingEnabled ? .green : .secondary
                    )
                }
                if let error = plugin.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .lineLimit(2)
                } else {
                    Text(plugin.permissionState.canCapture ? String(localized: "Keyboard/mouse can be shared with this device.") : plugin.permissionState.message)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Remote Input") { MainWindowState.shared.selectedTab = .remoteInput }
                .controlSize(.small)
        }
    }
}

// MARK: - Plugin toggles/status for the selected device

private struct DevicePluginsOverviewCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    private var manifests: [PluginManifest] { PluginRegistry.shared.manifests }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: String(format: String(localized: "Plugins for %@"), device.name),
                subtitle: String(localized: "Toggles and status belong only to the selected device. Other devices keep their own state.")
            )
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 8) {
                ForEach(manifests, id: \.id) { manifest in
                    let enabled = config.enabledPlugins(for: device.id).contains(manifest.id)
                    let supported = device.isPluginSupported(manifest)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: manifest.iconName)
                            .font(.system(size: 12))
                            .foregroundStyle((enabled && supported) ? AppTheme.green : .secondary)
                            .frame(width: 18)
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(manifest.displayName)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                if manifest.id == "sendnotifications" {
                                    StatusBadge(text: String(localized: "Experimental"), color: AppTheme.amber)
                                }
                                Spacer(minLength: 0)
                                if supported {
                                    StatusBadge(text: enabled ? String(localized: "On") : String(localized: "Off"), color: enabled ? .green : .secondary)
                                } else {
                                    StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                                }
                            }
                            Text(manifest.description)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if !supported {
                                UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                                    .padding(.top, 2)
                            }
                        }
                        Toggle("", isOn: Binding(
                            get: { config.enabledPlugins(for: device.id).contains(manifest.id) },
                            set: { on in
                                guard device.isPluginSupported(manifest) else { return }
                                var enabledPlugins = config.enabledPlugins(for: device.id)
                                if on { enabledPlugins.insert(manifest.id) }
                                else { enabledPlugins.remove(manifest.id) }
                                config.setEnabledPlugins(enabledPlugins, for: device.id)
                                DeviceManager.shared.reloadPlugins(for: device.id)
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .disabled(!supported)
                        .accessibilityLabel(Text(String(format: String(localized: "%@ for %@"), manifest.displayName, device.name)))
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.07), lineWidth: 1))
                    .opacity(supported ? 1 : 0.62)
                }
            }
        }
    }
}
