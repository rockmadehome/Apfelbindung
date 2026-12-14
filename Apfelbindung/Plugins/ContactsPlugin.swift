import Foundation

@MainActor
final class ContactsPlugin: PluginProtocol {
    let device: Device

    init(device: Device) {
        self.device = device
    }

    func canHandle(type: String) -> Bool {
        type == "kdeconnect.contacts.request_all_uids_timestamps"
            || type == "kdeconnect.contacts.request_vcards_by_uid"
    }

    func handle(packet: NetworkPacket) {
        switch packet.type {
        case "kdeconnect.contacts.request_all_uids_timestamps":
            handleRequestAllUIDsTimestamps()
        case "kdeconnect.contacts.request_vcards_by_uid":
            handleRequestVCards(packet)
        default:
            break
        }
    }

    private var isPaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private func handleRequestAllUIDsTimestamps() {
        let paired = isPaired
        switch ContactsRequestPolicy.decision(
            isPaired: paired,
            authorization: ContactsService.shared.authorizationState,
            request: .allUIDTimestamps
        ) {
        case .ignoreUnpaired:
            return
        case .respondEmpty:
            sendUIDTimestamps([])
        case .serveData:
            Task { @MainActor [weak self] in
                await self?.serveUIDTimestamps()
            }
        case .requestPermission:
            Task { @MainActor [weak self] in
                let state = await ContactsService.shared.requestAccessAndRefresh()
                guard let self, self.isPaired else { return }
                if state == .authorized {
                    await self.serveUIDTimestamps()
                } else {
                    self.sendUIDTimestamps([])
                }
            }
        }
    }

    private func handleRequestVCards(_ packet: NetworkPacket) {
        let requestedUIDs = ContactsPacketCodec.parseRequestedUIDs(
            body: packet.body.mapValues { $0.value }
        )
        let paired = isPaired
        switch ContactsRequestPolicy.decision(
            isPaired: paired,
            authorization: ContactsService.shared.authorizationState,
            request: .vCards
        ) {
        case .ignoreUnpaired:
            return
        case .respondEmpty:
            sendVCards([])
        case .serveData:
            Task { @MainActor [weak self] in
                await self?.serveVCards(requestedUIDs: requestedUIDs)
            }
        case .requestPermission:
            Task { @MainActor [weak self] in
                let state = await ContactsService.shared.requestAccessAndRefresh()
                guard let self, self.isPaired else { return }
                if state == .authorized {
                    await self.serveVCards(requestedUIDs: requestedUIDs)
                } else {
                    self.sendVCards([])
                }
            }
        }
    }

    private func serveUIDTimestamps() async {
        let snapshot = await ContactsService.shared.snapshotForRequest()
        guard isPaired else { return }
        let entries = ContactsResponsePolicy.uidTimestamps(
            isPaired: isPaired,
            authorization: ContactsService.shared.authorizationState,
            snapshot: snapshot
        ) ?? []
        sendUIDTimestamps(entries)
    }

    private func serveVCards(requestedUIDs: [String]) async {
        let snapshot = await ContactsService.shared.snapshotForRequest()
        guard isPaired else { return }
        let entries = ContactsResponsePolicy.vCards(
            requestedUIDs: requestedUIDs,
            isPaired: isPaired,
            authorization: ContactsService.shared.authorizationState,
            snapshot: snapshot
        ) ?? []
        sendVCards(entries)
    }

    private func sendUIDTimestamps(_ entries: [ContactsUIDTimestamp]) {
        guard isPaired else { return }
        let rawBody = ContactsPacketCodec.responseUIDsTimestampsBody(entries: entries)
        let body = rawBody.mapValues { AnyCodable($0) }
        device.send(NetworkPacket(type: "kdeconnect.contacts.response_uids_timestamps", body: body))
    }

    private func sendVCards(_ entries: [ContactsVCardEntry]) {
        guard isPaired else { return }
        let rawBody = ContactsPacketCodec.responseVCardsBody(entries: entries)
        let body = rawBody.mapValues { AnyCodable($0) }
        device.send(NetworkPacket(type: "kdeconnect.contacts.response_vcards", body: body))
    }
}
