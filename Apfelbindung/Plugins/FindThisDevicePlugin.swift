import Foundation
import AppKit

/// Finds this Mac from the phone. Subclasses `FindMyPhonePlugin` so the
/// existing "findmyphone" descriptor (and the UI/API cast to
/// `FindMyPhonePlugin`) keeps working without registering a second handler for
/// `kdeconnect.findmyphone.request`.
@MainActor
final class FindThisDevicePlugin: FindMyPhonePlugin {
    private var ringState = FindDeviceRingState()
    private var alertSound: NSSound?
    private var alertWindows: [NSWindow] = []
    private var alertTitleFields: [NSTextField] = []
    private var alertSubtitleFields: [NSTextField] = []
    private var localizationObserver: NSObjectProtocol?
    private var pulseTimer: Timer?
    private var pulseHigh = true

    var isRinging: Bool { ringState.isRinging }

    override init(device: Device) {
        super.init(device: device)
    }

    override func handle(packet: NetworkPacket) {
        guard packet.type == "kdeconnect.findmyphone.request" else { return }
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[FindThisDevice] Ignoring find request from unpaired device")
            return
        }
        if ringState.isRinging {
            stopAlert()
        } else {
            startAlert()
        }
    }

    /// Stops the ring and restores the output volume. Called by DeviceManager
    /// on plugin stop/disconnect/quit (the superclass relies on the protocol
    /// extension defaults for lifecycle hooks) and exposed for local cancel.
    func cancelAlert() {
        stopAlert()
    }

    private func startAlert() {
        let audioAvailable = SystemState.hasAudioOutput()
        var restoreSnapshot: OutputVolumeSnapshot?
        if audioAvailable {
            restoreSnapshot = SystemState.prepareLoudOutput()
            if restoreSnapshot != nil {
                KLog.log("[FindThisDevice] Output volume raised for alert")
            }
        } else {
            KLog.log("[FindThisDevice] No audio output available — showing visual alert only", level: .error)
        }
        guard ringState.start(restoreVolume: restoreSnapshot) else { return }
        showVisualAlert()
        if audioAvailable {
            playAlertSound()
        }
        KLog.log("[FindThisDevice] Ring started")
    }

    private func stopAlert() {
        let transition = ringState.stop()
        stopAlertSound()
        hideVisualAlert()
        if case .stopped(let restoreVolume) = transition {
            if let restoreVolume {
                SystemState.restoreOutput(restoreVolume)
                KLog.log("[FindThisDevice] Output volume restored")
            }
            KLog.log("[FindThisDevice] Ring stopped")
        }
    }

    private func playAlertSound() {
        stopAlertSound()
        let systemSound = URL(fileURLWithPath: "/System/Library/Sounds/Ping.aiff")
        let sound = NSSound(contentsOf: systemSound, byReference: true)
            ?? NSSound(named: NSSound.Name("Ping"))
            ?? NSSound(named: NSSound.Name("Glass"))
        guard let sound else {
            KLog.log("[FindThisDevice] Alert sound unavailable", level: .error)
            return
        }
        sound.loops = true
        sound.volume = 1.0
        alertSound = sound
        if !sound.play() {
            KLog.log("[FindThisDevice] Failed to play alert sound", level: .error)
        }
    }

    private func stopAlertSound() {
        alertSound?.stop()
        alertSound = nil
    }

    private func showVisualAlert() {
        hideVisualAlert()
        let screens = NSScreen.screens.isEmpty ? [NSScreen.main].compactMap { $0 } : NSScreen.screens
        for screen in screens {
            let frame = screen.frame
            let window = NSWindow(
                contentRect: frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = NSColor.systemRed.withAlphaComponent(0.65)
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.ignoresMouseEvents = true

            let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
            let title = NSTextField(labelWithString: String(localized: "Find My Mac"))
            title.font = NSFont.systemFont(ofSize: 64, weight: .bold)
            title.textColor = .white
            title.alignment = .center
            title.frame = NSRect(x: 0, y: frame.height / 2 - 40, width: frame.width, height: 80)
            let subtitle = NSTextField(labelWithString: String(localized: "Send another request from your phone to stop"))
            subtitle.font = NSFont.systemFont(ofSize: 22, weight: .medium)
            subtitle.textColor = .white
            subtitle.alignment = .center
            subtitle.frame = NSRect(x: 0, y: frame.height / 2 - 100, width: frame.width, height: 40)
            alertTitleFields.append(title)
            alertSubtitleFields.append(subtitle)
            content.addSubview(title)
            content.addSubview(subtitle)
            window.contentView = content
            window.alphaValue = 0.95
            window.orderFrontRegardless()
            alertWindows.append(window)
        }

        if localizationObserver == nil {
            localizationObserver = NotificationCenter.default.addObserver(
                forName: .localizationDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshAlertText()
                }
            }
        }
        pulseHigh = true
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pulseAlert()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pulseTimer = timer
    }

    private func hideVisualAlert() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        if let localizationObserver {
            NotificationCenter.default.removeObserver(localizationObserver)
            self.localizationObserver = nil
        }
        for window in alertWindows {
            window.orderOut(nil)
        }
        alertWindows.removeAll()
        alertTitleFields.removeAll()
        alertSubtitleFields.removeAll()
    }

    private func refreshAlertText() {
        let title = String(localized: "Find My Mac")
        let subtitle = String(localized: "Send another request from your phone to stop")
        for field in alertTitleFields {
            field.stringValue = title
        }
        for field in alertSubtitleFields {
            field.stringValue = subtitle
        }
    }

    private func pulseAlert() {
        pulseHigh.toggle()
        let alpha: CGFloat = pulseHigh ? 0.95 : 0.55
        for window in alertWindows {
            window.alphaValue = alpha
        }
    }
}
