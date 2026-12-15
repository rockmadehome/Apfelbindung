import SwiftUI
import AppKit

extension PresenterAction {
    var displayTitle: String {
        switch self {
        case .goLeft: return String(localized: "Left arrow")
        case .goRight: return String(localized: "Right arrow")
        case .goUp: return String(localized: "Up arrow")
        case .goDown: return String(localized: "Down arrow")
        case .goNext: return String(localized: "Next slide")
        case .goPrevious: return String(localized: "Previous slide")
        case .goBegin: return String(localized: "First slide")
        case .goEnd: return String(localized: "Last slide")
        case .goFullscreen: return String(localized: "Fullscreen (F5)")
        case .goBlackScreen: return String(localized: "Black screen")
        case .escape: return String(localized: "Escape")
        case .zoomIn: return String(localized: "Zoom in")
        case .zoomOut: return String(localized: "Zoom out")
        }
    }

    var systemImage: String {
        switch self {
        case .goLeft: return "arrow.left"
        case .goRight: return "arrow.right"
        case .goUp: return "arrow.up"
        case .goDown: return "arrow.down"
        case .goNext: return "forward.end.fill"
        case .goPrevious: return "backward.end.fill"
        case .goBegin: return "backward.to.line"
        case .goEnd: return "forward.to.line"
        case .goFullscreen: return "arrow.up.left.and.arrow.down.right"
        case .goBlackScreen: return "rectangle.fill"
        case .escape: return "escape"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        }
    }
}

/// Owns the native presenter window. Opening focuses an existing window,
/// closing it (locally or from the system) ends the presenter session and
/// releases remote/local presenter input so no capture or assertion survives.
@MainActor
final class PresenterWindowManager: NSObject, NSWindowDelegate {
    static let shared = PresenterWindowManager()

    private var window: NSWindow?
    private var deviceId: String?
    private var localizationObserver: NSObjectProtocol?

    private override init() {
        super.init()
        localizationObserver = NotificationCenter.default.addObserver(
            forName: .localizationDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.title = String(localized: "Apfelbindung Presenter")
            }
        }
    }

    deinit {
        if let localizationObserver {
            NotificationCenter.default.removeObserver(localizationObserver)
        }
    }

    func open(deviceId: String) {
        if let existing = window, self.deviceId == deviceId {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        if window != nil {
            close(releasingInput: true)
        }
        self.deviceId = deviceId
        let hosting = NSHostingView(rootView: PresenterView(deviceId: deviceId))
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = String(localized: "Apfelbindung Presenter")
        newWindow.contentView = hosting
        newWindow.isReleasedWhenClosed = false
        newWindow.minSize = NSSize(width: 500, height: 380)
        newWindow.delegate = self
        newWindow.center()
        self.window = newWindow
        NSApp.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
    }

    func closeIfDevice(_ id: String) {
        guard deviceId == id else { return }
        close(releasingInput: true)
    }

    func close(releasingInput: Bool) {
        let current = window
        let id = deviceId
        window = nil
        deviceId = nil
        if releasingInput, let id, let device = DeviceManager.shared.devices[id] {
            (device.plugins["presenter"] as? PresenterPlugin)?.endSession()
            InputEventController.shared.stopRemoteInput(for: device, source: "presenter-local")
            InputEventController.shared.stopRemoteInput(for: device, source: "presenter")
        }
        PresenterPointerOverlayController.shared.cleanup()
        current?.delegate = nil
        current?.orderOut(nil)
        current?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        let id = deviceId
        window = nil
        deviceId = nil
        PresenterPointerOverlayController.shared.cleanup()
        if let id, let device = DeviceManager.shared.devices[id] {
            (device.plugins["presenter"] as? PresenterPlugin)?.endSession()
            InputEventController.shared.stopRemoteInput(for: device, source: "presenter-local")
            InputEventController.shared.stopRemoteInput(for: device, source: "presenter")
        }
    }
}

struct PresenterView: View {
    let deviceId: String
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var config = Config.shared
    @ObservedObject var localization = LocalizationManager.shared

    var body: some View {
        content
            .environment(\.locale, localization.locale)
    }

    @ViewBuilder
    private var content: some View {
        if let device = manager.devices[deviceId] {
            if !device.isPluginSupported("presenter") {
                PresenterUnavailableView(
                    device: device,
                    message: device.unsupportedFeatureMessage,
                    badgeText: String(localized: "Not supported")
                )
            } else if let plugin = device.plugins["presenter"] as? PresenterPlugin {
                PresenterActiveView(device: device, plugin: plugin)
            } else {
                PresenterUnavailableView(
                    device: device,
                    message: String(localized: "The Presenter plugin is disabled for this device. Enable it in Settings to receive presenter controls.")
                )
            }
        } else {
            EmptyStatePane(
                icon: "play.rectangle",
                title: String(localized: "Device unavailable"),
                message: String(localized: "The selected device is no longer available. Close this window and reconnect the device.")
            )
            .frame(width: 600, height: 440)
        }
    }
}

private struct PresenterActiveView: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: PresenterPlugin
    @ObservedObject var input = InputEventController.shared
    @ObservedObject var accessibility = AccessibilityPermission.shared
    @State private var localLastAction: PresenterAction?
    @State private var localError: String?

    private var isConnected: Bool { device.connectionState == .paired }
    private var canControl: Bool { isConnected && accessibility.status.canPostEvents }
    private var currentAction: PresenterAction? { plugin.lastAction ?? localLastAction }
    private var isActive: Bool { plugin.isSessionActive || localLastAction != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Presenter")
                        .font(.system(size: 18, weight: .bold))
                    Text(String(format: String(localized: "%@ · %@"), device.name, connectionStateLabel(for: device)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(
                    text: plugin.isSessionActive ? String(localized: "Active (phone)") : (localLastAction != nil ? String(localized: "Active (Mac)") : (isConnected ? String(localized: "Waiting") : String(localized: "Offline"))),
                    color: plugin.isSessionActive ? .green : (localLastAction != nil ? AppTheme.green : (isConnected ? .secondary : AppTheme.amber))
                )
            }

            if !accessibility.status.canPostEvents {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "Accessibility permission required"),
                    message: String(format: String(localized: "Without Accessibility, presenter keys cannot be sent to the focused Mac app. %@"), accessibility.status.actionMessage),
                    tint: AppTheme.amber
                )
                HStack(spacing: 8) {
                    Button("Request Access") { PermissionCenter.shared.requestAccessibility() }
                    Button("Open System Settings") { _ = accessibility.openSystemSettings() }
                    Button("Re-check") { accessibility.refresh() }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            if !isConnected {
                BannerView(
                    icon: "wifi.slash",
                    title: String(localized: "Device not connected"),
                    message: String(format: String(localized: "Presenter commands from %@ are unavailable until it reconnects. Controls are disabled so no success is simulated."), device.name),
                    tint: AppTheme.amber
                )
            }

            if let error = plugin.lastError ?? localError ?? input.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Preview / status surface
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(currentAction == .goBlackScreen
                          ? AnyShapeStyle(Color.black.opacity(0.85))
                          : AnyShapeStyle(LinearGradient(colors: [AppTheme.green.opacity(0.14), AppTheme.green.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(spacing: 6) {
                    if currentAction == .goBlackScreen {
                        Text("Black screen requested")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: isActive ? "play.rectangle.fill" : "play.rectangle")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(AppTheme.green)
                        Text(isActive ? String(localized: "Presenter active") : String(localized: "Waiting for presenter session"))
                            .font(.system(size: 14, weight: .semibold))
                        if let action = currentAction {
                            Text(String(format: String(localized: "Last action: %@"), action.displayTitle))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
            }
            .frame(height: 150)

            HStack(spacing: 8) {
                presenterControl(.goPrevious, label: String(localized: "Previous"))
                presenterControl(.goNext, label: String(localized: "Next"), prominent: true)
                presenterControl(.goBegin, label: String(localized: "Begin"))
                presenterControl(.goEnd, label: String(localized: "End"))
                Divider().frame(height: 22)
                presenterControl(.goFullscreen, label: String(localized: "Fullscreen"))
                presenterControl(.goBlackScreen, label: String(localized: "Black"))
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local controls send navigation keys to the focused Mac app. Closing this window or exiting releases presenter input.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let date = plugin.lastActionDate, plugin.isSessionActive {
                        Text(String(format: String(localized: "Last phone action %@"), localizedRelativeDate(date)))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button("Exit Presenter Mode") {
                    exitPresenter()
                }
                .controlSize(.regular)
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.danger)
                .accessibilityLabel("Exit presenter mode and release input")
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(minWidth: 500, minHeight: 380, alignment: .topLeading)
        .onAppear {
            plugin.refreshPermissionState()
            accessibility.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            plugin.refreshPermissionState()
            accessibility.refresh()
        }
    }

    @ViewBuilder
    private func presenterControl(_ action: PresenterAction, label: String, prominent: Bool = false) -> some View {
        let button = Button {
            performLocal(action)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .disabled(!canControl)
        .accessibilityLabel(String(format: String(localized: "%@ slide"), label))

        if prominent {
            button.buttonStyle(.borderedProminent).tint(AppTheme.green).controlSize(.small)
        } else {
            button.buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func performLocal(_ action: PresenterAction) {
        guard isConnected else {
            localError = String(localized: "Device is not connected.")
            return
        }
        guard accessibility.status.canPostEvents else {
            localError = accessibility.status.actionMessage
            return
        }
        guard let key = PresenterActionParser.targetKey(for: action) else {
            localError = String(localized: "Could not send presenter key event.")
            return
        }
        if input.pressSpecialKey(key) {
            localLastAction = action
            localError = nil
            input.recordActivity(for: device, source: "presenter-local")
        } else {
            localError = input.lastError ?? String(localized: "Could not send presenter key event.")
        }
    }

    private func exitPresenter() {
        plugin.endSession()
        input.stopRemoteInput(for: device, source: "presenter-local")
        input.stopRemoteInput(for: device, source: "presenter")
        PresenterWindowManager.shared.close(releasingInput: true)
    }
}

private struct PresenterUnavailableView: View {
    @ObservedObject var device: Device
    let message: String
    var badgeText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Presenter")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                StatusBadge(text: badgeText ?? String(localized: "Unavailable"), color: .secondary)
            }
            Text(String(format: String(localized: "%@ · %@"), device.name, connectionStateLabel(for: device)))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            BannerView(
                icon: "exclamationmark.triangle.fill",
                title: String(localized: "Presenter unavailable"),
                message: message,
                tint: AppTheme.amber
            )
            Spacer()
            HStack {
                Spacer()
                Button("Close") {
                    PresenterWindowManager.shared.close(releasingInput: true)
                }
                .controlSize(.regular)
            }
        }
        .padding(18)
        .frame(minWidth: 500, minHeight: 380, alignment: .topLeading)
    }
}
