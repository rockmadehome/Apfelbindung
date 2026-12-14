import Foundation
import AppKit
import UniformTypeIdentifiers

@MainActor
class ClipboardPlugin: PluginProtocol {
    let device: Device
    // All plugins share one Mac pasteboard. Track its origin by change count,
    // not by text (which the user can legitimately copy again later).
    private static var observedChangeCount = NSPasteboard.general.changeCount
    private static var updateTimestamp: Int64 = 0
    private static var remoteChangeCount: Int?
    private var clipboardTimer: Timer?
    private var lastChangeCount = 0

    init(device: Device) {
        self.device = device
    }

    deinit {
        // Timer invalidation must happen on the thread that created it (main thread).
        // Since deinit can run on any thread, schedule it on main.
        if let timer = clipboardTimer {
            DispatchQueue.main.async { timer.invalidate() }
        }
    }

    func start() {
        guard clipboardTimer == nil else { return }
        Self.observeLocalChange()
        lastChangeCount = Self.observedChangeCount
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkClipboard() }
        }
        if Config.shared.clipboardEnabled(.send, for: device.id),
           Self.updateTimestamp > 0, Self.remoteChangeCount != Self.observedChangeCount {
            sendCurrentClipboard(timestamp: Self.updateTimestamp)
        }
    }

    func stop() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        TransferManager.shared.cancelTransfers(forDevice: device.id, purpose: .clipboardFile)
    }

    func onDisconnect() {
        TransferManager.shared.cancelTransfers(forDevice: device.id, purpose: .clipboardFile)
    }

    func canHandle(type: String) -> Bool {
        type == "kdeconnect.clipboard"
            || type == "kdeconnect.clipboard.connect"
            || type == "kdeconnect.clipboard.file"
    }

    func handle(packet: NetworkPacket) {
        guard Config.shared.clipboardEnabled(.receive, for: device.id) else { return }
        if packet.type == "kdeconnect.clipboard.file" {
            handleIncomingFile(packet)
            return
        }
        guard let content = packet.body["content"]?.value as? String else { return }
        guard content.utf8.count <= 131072 else { return }
        Self.observeLocalChange()
        var remoteTimestamp: Int64?
        if packet.type == "kdeconnect.clipboard.connect" {
            let value = packet.body["timestamp"]?.value
            let timestamp = value as? Int64 ?? (value as? Int).map { Int64($0) }
            guard let timestamp, timestamp > 0, timestamp >= Self.updateTimestamp else { return }
            remoteTimestamp = min(timestamp, Self.nowMilliseconds())
        }

        if Self.applyRemoteText(content, timestamp: remoteTimestamp) {
            KLog.log("[Clipboard] Received from \(device.name): \(content.utf8.count) bytes")
        }
    }

    private func handleIncomingFile(_ packet: NetworkPacket) {
        let filename = packet.body["filename"]?.value as? String
            ?? packet.body["name"]?.value as? String
        let port = PayloadTransferValidation.parsePort(packet.payloadTransferInfo?["port"]?.value)
        let directory = Self.clipboardDirectory()
        TransferManager.shared.receiveFile(
            device: device,
            peerHost: device.kdeConn?.host,
            port: port,
            filename: filename,
            expectedSize: packet.payloadSize,
            destinationDirectory: directory,
            purpose: .clipboardFile,
            completion: { [weak self] record in
                guard let self else { return }
                switch record.state {
                case .completed:
                    guard Config.shared.clipboardEnabled(.receive, for: self.device.id),
                          (self.device.plugins["clipboard"] as? ClipboardPlugin) === self,
                          let url = record.localURL,
                          FileManager.default.fileExists(atPath: url.path) else { return }
                    if Self.applyRemoteFile(url) {
                        KLog.log("[Clipboard] Received file from \(self.device.name): \(record.filename) (\(record.expectedBytes) bytes)")
                    }
                case .failed:
                    KLog.log("[Clipboard] File transfer failed: \(record.errorMessage ?? "unknown")")
                case .cancelled:
                    KLog.log("[Clipboard] File transfer cancelled")
                default:
                    break
                }
            }
        )
    }

    @discardableResult
    static func applyRemoteText(_ text: String, timestamp: Int64? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        guard pasteboard.string(forType: .string) != text else { return false }
        pasteboard.clearContents()
        let written = pasteboard.setString(text, forType: .string)
        observedChangeCount = pasteboard.changeCount
        remoteChangeCount = observedChangeCount
        updateTimestamp = timestamp ?? nowMilliseconds()
        return written
    }

    @discardableResult
    static func applyRemoteFile(_ url: URL, timestamp: Int64? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        observeLocalChange()
        pasteboard.clearContents()
        var written = pasteboard.writeObjects([url as NSURL])
        if written, isImageFile(url) {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = (attrs[.size] as? NSNumber)?.int64Value,
               size <= PayloadTransferLimits.clipboardInlineImageMaxBytes,
               let image = NSImage(contentsOf: url),
               let tiff = image.tiffRepresentation {
                if pasteboard.setData(tiff, forType: .tiff) { written = true }
            }
        }
        observedChangeCount = pasteboard.changeCount
        remoteChangeCount = observedChangeCount
        updateTimestamp = timestamp ?? nowMilliseconds()
        return written
    }

    private static func observeLocalChange() {
        let count = NSPasteboard.general.changeCount
        guard count != observedChangeCount else { return }
        observedChangeCount = count
        remoteChangeCount = nil
        updateTimestamp = nowMilliseconds()
    }

    private static func nowMilliseconds() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func checkClipboard() {
        guard clipboardTimer != nil else { return }
        Self.observeLocalChange()
        let count = Self.observedChangeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard Self.remoteChangeCount != count,
              Config.shared.clipboardEnabled(.send, for: device.id) else { return }
        sendCurrentClipboard()
    }

    func sendCurrentClipboard() {
        sendCurrentClipboard(timestamp: nil)
    }

    private func sendCurrentClipboard(timestamp: Int64?) {
        guard device.connectionState == .paired else { return }
        let pasteboard = NSPasteboard.general

        let fileURLs = Self.fileURLsOnPasteboard(pasteboard)
        if !fileURLs.isEmpty {
            for url in fileURLs {
                sendClipboardFile(url: url, filename: url.lastPathComponent, cleanupSource: false)
            }
            return
        }

        if let png = Self.pngDataFromPasteboard(pasteboard), !png.isEmpty {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("apfelbindung-clipboard-\(UUID().uuidString).png")
            do {
                try png.write(to: tempURL, options: .atomic)
                sendClipboardFile(url: tempURL, filename: "clipboard.png", cleanupSource: true)
            } catch {
                _ = TransferManager.shared.reportFailure(
                    deviceId: device.id,
                    direction: .send,
                    purpose: .clipboardFile,
                    filename: "clipboard.png",
                    errorMessage: String(localized: "Could not prepare clipboard image")
                )
                KLog.log("[Clipboard] Failed to prepare clipboard image: \(error.localizedDescription)")
            }
            return
        }

        guard let content = pasteboard.string(forType: .string) else { return }
        // Cap clipboard sync at 128KB to prevent OOM on the phone
        guard content.utf8.count <= 131072 else {
            _ = TransferManager.shared.reportFailure(
                deviceId: device.id,
                direction: .send,
                purpose: .clipboardFile,
                filename: "clipboard.txt",
                errorMessage: String(localized: "Clipboard text too large")
            )
            KLog.log("[Clipboard] Skipping oversized clipboard: \(content.utf8.count) bytes")
            return
        }

        var body = ["content": AnyCodable(content)]
        if let timestamp { body["timestamp"] = AnyCodable(timestamp) }
        let type = timestamp == nil ? "kdeconnect.clipboard" : "kdeconnect.clipboard.connect"
        let packet = NetworkPacket(type: type, body: body)
        device.send(packet)
        KLog.log("[Clipboard] Sent to \(device.name) (\(content.utf8.count) bytes)")
    }

    private func sendClipboardFile(url: URL, filename: String, cleanupSource: Bool) {
        TransferManager.shared.sendFile(
            device: device,
            sourceURL: url,
            filename: filename,
            packetType: "kdeconnect.clipboard.file",
            purpose: .clipboardFile,
            cleanupSourceOnCompletion: cleanupSource,
            completion: { record in
                switch record.state {
                case .completed:
                    KLog.log("[Clipboard] Sent file \(record.filename) (\(record.transferredBytes) bytes) to \(self.device.name)")
                case .failed:
                    KLog.log("[Clipboard] File transfer failed: \(record.errorMessage ?? "unknown")")
                case .cancelled:
                    KLog.log("[Clipboard] File transfer cancelled: \(record.filename)")
                default:
                    break
                }
            }
        )
    }

    private static func clipboardDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let directory = appSupport
            .appendingPathComponent("Apfelbindung", isDirectory: true)
            .appendingPathComponent("Clipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func fileURLsOnPasteboard(_ pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) ?? []
        return objects.compactMap { object -> URL? in
            if let url = object as? URL { return url }
            if let url = object as? NSURL { return url as URL }
            return nil
        }.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func pngDataFromPasteboard(_ pasteboard: NSPasteboard) -> Data? {
        if let data = pasteboard.data(forType: .png), !data.isEmpty {
            return data
        }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        guard pasteboard.availableType(from: [.tiff, .png]) != nil else { return nil }
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    private static func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }
}
