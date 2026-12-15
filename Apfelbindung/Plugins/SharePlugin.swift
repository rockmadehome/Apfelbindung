import Foundation
import UserNotifications
import AppKit

@MainActor
class SharePlugin: PluginProtocol {
    let device: Device

    init(device: Device) {
        self.device = device
        // Clean up stale .partial files older than 1 day
        Self.cleanupStalePartialFiles()
    }

    private static var lastCleanupTime = Date.distantPast
    private static let cleanupLock = NSLock()
    private static func cleanupStalePartialFiles() {
        cleanupLock.lock()
        guard Date().timeIntervalSince(lastCleanupTime) > 3600 else { cleanupLock.unlock(); return }
        lastCleanupTime = Date()
        cleanupLock.unlock()
        let downloadPath = Config.shared.downloadDirectory
        let downloadsDir = URL(fileURLWithPath: downloadPath, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: downloadsDir.path) else { return }
        let oneDayAgo = Date().addingTimeInterval(-24 * 60 * 60)
        for file in files where file.hasSuffix(".partial") {
            let fullPath = downloadsDir.appendingPathComponent(file).path
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fullPath),
               let modDate = attrs[.modificationDate] as? Date, modDate < oneDayAgo {
                try? FileManager.default.removeItem(atPath: fullPath)
                KLog.log("[Share] Cleaned up stale partial file: \(file)")
            }
        }
    }

    func canHandle(type: String) -> Bool { type == "kdeconnect.share.request" }

    func handle(packet: NetworkPacket) {
        if let urlString = packet.body["url"]?.value as? String {
            if let nsurl = URL(string: urlString),
               let scheme = nsurl.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                // Log only scheme/host: paths and query strings may contain user content.
                KLog.log("[Share] Received URL (scheme=\(scheme), host=\(nsurl.host ?? "unknown"))")
                NSWorkspace.shared.open(nsurl)
            } else {
                KLog.log("[Share] Rejected non-HTTP URL scheme")
            }
            return
        }

        if let text = packet.body["text"]?.value as? String {
            KLog.log("[Share] Received text (\(text.utf8.count) bytes)")
            ClipboardPlugin.applyRemoteText(text)
            return
        }

        if let filename = packet.body["filename"]?.value as? String {
            let payloadSize = packet.payloadSize
            let port = PayloadTransferValidation.parsePort(packet.payloadTransferInfo?["port"]?.value)
            let downloadsDir = URL(fileURLWithPath: Config.shared.downloadDirectory, isDirectory: true)
            KLog.log("[Share] Receiving file: \(PayloadTransferValidation.sanitizeFilename(filename)) (\(payloadSize ?? 0) bytes) port=\(port ?? 0)")
            TransferManager.shared.receiveFile(
                device: device,
                peerHost: device.kdeConn?.host,
                port: port,
                filename: filename,
                expectedSize: payloadSize,
                destinationDirectory: downloadsDir,
                purpose: .share,
                completion: { [weak self] record in
                    self?.handleReceiveFinished(record)
                }
            )
        }
    }

    func sendFile(url: URL) {
        TransferManager.shared.sendFile(
            device: device,
            sourceURL: url,
            filename: url.lastPathComponent,
            packetType: "kdeconnect.share.request",
            purpose: .share,
            completion: { [weak self] record in
                self?.handleSendFinished(record)
            }
        )
    }

    // MARK: - Transfer progress / control (used by UI in later slices)

    var transfers: [PayloadTransferRecord] {
        TransferManager.shared.transfers(forDevice: device.id, purpose: .share)
    }

    func cancelTransfer(id: String) {
        TransferManager.shared.cancelTransfer(id: id)
    }

    func retryTransfer(id: String) {
        TransferManager.shared.retryTransfer(id: id)
    }

    func stop() {
        TransferManager.shared.cancelTransfers(forDevice: device.id, purpose: .share)
    }

    func onDisconnect() {
        TransferManager.shared.cancelTransfers(forDevice: device.id, purpose: .share)
    }

    private func handleSendFinished(_ record: PayloadTransferRecord) {
        switch record.state {
        case .completed:
            KLog.log("[Share] File sent via TLS: \(record.filename) (\(record.transferredBytes) bytes)")
            showFileSentNotification(filename: record.filename)
        case .failed:
            KLog.log("[Share] File send failed: \(record.errorMessage ?? "unknown")")
            showFileSendFailedNotification(
                filename: record.filename,
                message: record.errorMessage ?? String(localized: "Phone did not connect. Check firewall settings.")
            )
        case .cancelled:
            KLog.log("[Share] File send cancelled: \(record.filename)")
        default:
            break
        }
    }

    private func handleReceiveFinished(_ record: PayloadTransferRecord) {
        switch record.state {
        case .completed:
            guard let path = record.localURL?.path else {
                showFileFailedNotification(filename: record.filename)
                return
            }
            KLog.log("[Share] File saved: \(path) (\(record.transferredBytes)/\(record.expectedBytes) bytes)")
            showFileReceivedNotification(filename: record.filename, path: path)
            // Supported Mac-local source for experimental Mac-to-phone notifications:
            // notify the paired phone that a file was received (policy-gated).
            (device.plugins["sendnotifications"] as? SendNotificationsPlugin)?
                .sendFileReceivedNotification(filename: record.filename, uniqueID: record.id)
        case .failed:
            KLog.log("[Share] File download failed: \(record.errorMessage ?? "unknown")")
            showFileFailedNotification(filename: record.filename)
        case .cancelled:
            KLog.log("[Share] File download cancelled: \(record.filename)")
        default:
            break
        }
    }

    // MARK: - Notifications

    private func showFileReceivedNotification(filename: String, path: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "File Received")
        content.body = filename
        content.sound = .default
        content.categoryIdentifier = "FILE_RECEIVED"
        content.userInfo = ["filePath": path]

        let request = UNNotificationRequest(identifier: "file-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func showFileFailedNotification(filename: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "File Transfer Failed")
        content.body = filename
        content.sound = .default

        let request = UNNotificationRequest(identifier: "file-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func showFileSentNotification(filename: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "File Sent")
        content.body = filename
        content.sound = .default

        let request = UNNotificationRequest(identifier: "file-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func showFileSendFailedNotification(filename: String, message: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "File Send Failed")
        content.body = "\(filename) — \(message)"
        content.sound = .default

        let request = UNNotificationRequest(identifier: "file-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
