import SwiftUI
import AppKit

struct MessagesView: View {
    @ObservedObject var device: Device
    @ObservedObject var smsStore = SMSStore.shared
    @ObservedObject var transfers = TransferManager.shared
    @ObservedObject var config = Config.shared

    @State private var selectedThreadId: Int64?
    @State private var messageText = ""

    private var smsPlugin: SMSPlugin? {
        device.plugins["sms"] as? SMSPlugin
    }

    private var conversations: [SMSConversation] {
        smsStore.conversations(for: device.id)
    }

    private var isOnline: Bool { device.connectionState == .paired }
    private var smsSupported: Bool { device.isPluginSupported("sms") }
    private var canSendRemote: Bool { isOnline && smsSupported && smsPlugin != nil }

    var body: some View {
        HStack(spacing: 0) {
            conversationPane
            Divider()
            VStack(spacing: 0) {
                messageThreadPane
                Divider()
                transfersPane
            }
        }
        .onAppear { prepare() }
        .onChange(of: device.id) { _, _ in
            selectedThreadId = nil
            messageText = ""
            prepare()
        }
    }

    private func prepare() {
        smsStore.loadCache(deviceId: device.id)
        smsStore.requestConversationsIfNeeded(deviceId: device.id)
    }

    // MARK: - Conversation list

    private var conversationPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Messages")
                    .font(.system(size: 18, weight: .bold))
                Text(String(format: String(localized: "Conversations · %@"), device.name))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if !smsSupported {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "Not supported"),
                    message: device.unsupportedFeatureMessage,
                    tint: AppTheme.amber
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            } else if smsPlugin == nil {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "SMS plugin disabled"),
                    message: String(format: String(localized: "Enable SMS Messages for %@ in Settings to send, request conversations, and download attachments."), device.name),
                    tint: AppTheme.amber
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            } else if !isOnline {
                BannerView(
                    icon: "wifi.slash",
                    title: String(localized: "Device offline"),
                    message: String(format: String(localized: "Showing cached conversations. Connect %@ to send or refresh."), device.name),
                    tint: .secondary
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }

            Divider()

            if conversations.isEmpty {
                if smsStore.isLoadingConversations(for: device.id) {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading conversations…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStatePane(
                        icon: "message",
                        title: String(localized: "No Conversations"),
                        message: canSendRemote
                            ? String(format: String(localized: "Pulling conversations from %@…"), device.name)
                            : String(localized: "Connect a paired device with SMS enabled to see messages.")
                    )
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(conversations) { convo in
                            ConversationButtonRow(
                                conversation: convo,
                                isSelected: selectedThreadId == convo.id
                            ) {
                                selectConversation(convo)
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
        .frame(width: 250)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func selectConversation(_ convo: SMSConversation) {
        selectedThreadId = convo.id
        markRead(threadId: convo.id)
        if messagesForThread(convo.id).isEmpty {
            requestConversation(convo.id)
        }
    }

    // MARK: - Thread

    private func messagesForThread(_ threadId: Int64) -> [SMSMessage] {
        smsStore.messages(for: device.id, threadId: threadId)
    }

    private func requestConversation(_ threadId: Int64) {
        guard smsSupported else { return }
        smsPlugin?.requestConversation(threadId: threadId)
    }

    private func markRead(threadId: Int64) {
        if smsSupported, let plugin = smsPlugin {
            plugin.markThreadRead(threadId: threadId)
        } else {
            _ = smsStore.markThreadRead(deviceId: device.id, threadId: threadId)
        }
    }

    private func sendSMS() {
        let trimmed = messageText
        guard smsSupported,
              !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let threadId = selectedThreadId,
              let convo = conversations.first(where: { $0.id == threadId }),
              let plugin = smsPlugin else { return }
        plugin.sendSMS(threadId: threadId, phoneNumber: convo.phoneNumber, body: trimmed)
        messageText = ""
    }

    @ViewBuilder
    private var messageThreadPane: some View {
        if let threadId = selectedThreadId,
           let convo = conversations.first(where: { $0.id == threadId }) {
            VStack(spacing: 0) {
                threadHeader(convo: convo)
                Divider()

                let msgs = messagesForThread(threadId)
                if smsStore.isLoadingMessages(for: device.id) == threadId {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading messages…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if msgs.isEmpty {
                    EmptyStatePane(
                        icon: "bubble.left.and.bubble.right",
                        title: String(localized: "No messages yet"),
                        message: canSendRemote
                            ? String(format: String(localized: "Messages will appear when %@ returns this conversation."), device.name)
                            : String(localized: "Connect the device to load this conversation.")
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(msgs) { msg in
                                    MessageBubbleRow(
                                        message: msg,
                                        isOnline: canSendRemote,
                                        onRetryDelivery: { smsPlugin?.retrySMS(messageID: msg.id) },
                                        onDiscardDelivery: { smsPlugin?.discardSMS(messageID: msg.id) },
                                        onDownloadAttachment: { attachment in
                                            smsPlugin?.requestAttachment(
                                                threadId: msg.threadId,
                                                messageId: msg.id,
                                                attachmentId: attachment.id
                                            )
                                        },
                                        onCancelAttachment: { attachment in
                                            smsPlugin?.cancelAttachmentDownload(
                                                threadId: msg.threadId,
                                                messageId: msg.id,
                                                attachmentId: attachment.id
                                            )
                                        },
                                        onRetryAttachment: { attachment in
                                            smsPlugin?.retryAttachment(
                                                threadId: msg.threadId,
                                                messageId: msg.id,
                                                attachmentId: attachment.id
                                            )
                                        }
                                    )
                                    .id(msg.id)
                                }
                            }
                            .padding(12)
                        }
                        .onChange(of: msgs.count) { _, _ in
                            if let last = msgs.last {
                                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                        .onAppear {
                            if let last = msgs.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()
                composeBar
            }
        } else {
            EmptyStatePane(
                icon: "message.fill",
                title: String(localized: "SMS Messages"),
                message: String(format: String(localized: "Select a conversation to view messages for %@."), device.name)
            )
        }
    }

    private func threadHeader(convo: SMSConversation) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(convo.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if convo.unreadCount > 0 {
                        StatusBadge(text: String(format: String(localized: "%lld unread"), convo.unreadCount), color: AppTheme.green)
                    }
                }
                Text(convo.phoneNumber.isEmpty ? String(localized: "Unknown number") : convo.phoneNumber)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let threadId = selectedThreadId {
                Button("Mark Read") {
                    markRead(threadId: threadId)
                }
                .controlSize(.small)
                .disabled(convo.unreadCount == 0 || !smsSupported)
            }
            Button("Refresh") {
                if let threadId = selectedThreadId {
                    requestConversation(threadId)
                }
            }
            .controlSize(.small)
            .disabled(smsPlugin == nil || !isOnline || !smsSupported)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var composeBar: some View {
        HStack(spacing: 8) {
            TextField("Type a message…", text: $messageText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { sendSMS() }
                .disabled(smsPlugin == nil || !smsSupported)
            Button(action: sendSMS) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(
                        messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || smsPlugin == nil || !smsSupported
                            ? .secondary
                            : AppTheme.green
                    )
            }
            .buttonStyle(.plain)
            .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || smsPlugin == nil || !smsSupported)
            .accessibilityLabel("Send message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Transfers

    private var deviceTransfers: [PayloadTransferRecord] {
        transfers.transfers(forDevice: device.id)
            .filter { $0.purpose == .share || $0.purpose == .clipboardFile }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var transfersPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transfers")
                    .font(.system(size: 12, weight: .semibold))
                if !deviceTransfers.isEmpty {
                    StatusBadge(text: String(deviceTransfers.count), color: AppTheme.green)
                }
                Spacer()
                Text(String(format: String(localized: "Files for %@"), device.name))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()

            if deviceTransfers.isEmpty {
                Text("No file or clipboard transfers for this device.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(deviceTransfers) { record in
                            TransferRow(
                                record: record,
                                onCancel: { TransferManager.shared.cancelTransfer(id: record.id) },
                                onRetry: { TransferManager.shared.retryTransfer(id: record.id) }
                            )
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 170)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }
}

// MARK: - Conversation row

private struct ConversationButtonRow: View {
    let conversation: SMSConversation
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(isSelected ? AppTheme.green : Color.primary.opacity(0.08))
                        .frame(width: 34, height: 34)
                    Text(String(conversation.name.prefix(2)).uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : .secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(conversation.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Text(conversation.lastMessageDate, style: .relative)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    HStack {
                        Text(conversation.lastMessage.isEmpty ? conversation.phoneNumber : conversation.lastMessage)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if conversation.unreadCount > 0 {
                            Text(String(conversation.unreadCount))
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(AppTheme.green))
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? AppTheme.greenSoft : (hovered ? Color.primary.opacity(0.04) : .clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? AppTheme.green.opacity(0.4) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel({
            if conversation.unreadCount > 0 {
                return String(format: String(localized: "%@, %lld unread"), conversation.name, conversation.unreadCount)
            }
            return conversation.name
        }())
    }
}

// MARK: - Message bubble and delivery state

private struct MessageBubbleRow: View {
    let message: SMSMessage
    let isOnline: Bool
    let onRetryDelivery: () -> Void
    let onDiscardDelivery: () -> Void
    let onDownloadAttachment: (SMSAttachment) -> Void
    let onCancelAttachment: (SMSAttachment) -> Void
    let onRetryAttachment: (SMSAttachment) -> Void

    var body: some View {
        HStack {
            if message.isFromMe { Spacer(minLength: 50) }
            VStack(alignment: message.isFromMe ? .trailing : .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 4) {
                    if !message.body.isEmpty {
                        Text(message.body)
                            .font(.system(size: 12))
                            .foregroundStyle(message.isFromMe ? .white : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !message.attachments.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(message.attachments) { attachment in
                                AttachmentRowView(
                                    attachment: attachment,
                                    isOnline: isOnline,
                                    onDownload: { onDownloadAttachment(attachment) },
                                    onCancel: { onCancelAttachment(attachment) },
                                    onRetry: { onRetryAttachment(attachment) }
                                )
                            }
                        }
                        .padding(.top, message.body.isEmpty ? 0 : 4)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(deliveryBubbleColor)
                )
                .frame(maxWidth: 420, alignment: message.isFromMe ? .trailing : .leading)

                HStack(spacing: 5) {
                    Text(message.date, style: .time)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    if message.isFromMe {
                        deliveryStateView
                    }
                }
                .padding(.horizontal, 4)
            }
            if !message.isFromMe { Spacer(minLength: 50) }
        }
        .padding(.horizontal, 2)
    }

    private var deliveryBubbleColor: Color {
        if message.isFromMe {
            switch message.effectiveDeliveryState {
            case .failed: return AppTheme.danger.opacity(0.85)
            case .unconfirmed: return AppTheme.amber
            default: return AppTheme.green
            }
        }
        return Color.primary.opacity(0.07)
    }

    @ViewBuilder
    private var deliveryStateView: some View {
        switch message.effectiveDeliveryState {
        case .sending:
            HStack(spacing: 3) {
                ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 9, height: 9)
                Text("Sending…")
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        case .sent:
            Label("Sent", systemImage: "checkmark")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
        case .unconfirmed:
            deliveryIssueView(prefix: String(localized: "Not confirmed"), detail: message.deliveryError, color: AppTheme.amber)
        case .failed:
            deliveryIssueView(prefix: String(localized: "Failed"), detail: message.deliveryError, color: AppTheme.danger)
        case .none:
            EmptyView()
        }
    }

    private func deliveryIssueView(prefix: String, detail: String?, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(detail?.isEmpty == false ? String(format: String(localized: "%@: %@"), prefix, detail!) : prefix)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(2)
            Button("Retry", action: onRetryDelivery)
                .buttonStyle(.link)
                .font(.system(size: 9, weight: .semibold))
                .disabled(!isOnline)
            Button("Discard", action: onDiscardDelivery)
                .buttonStyle(.link)
                .font(.system(size: 9))
                .disabled(!isOnline)
        }
    }
}

// MARK: - Attachment row (MMS)

private struct AttachmentRowView: View {
    let attachment: SMSAttachment
    let isOnline: Bool
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onRetry: () -> Void
    @State private var localMessage: String?
    @State private var localError: String?

    private var iconName: String {
        if let mime = attachment.mimeType, mime.hasPrefix("image/") { return "photo" }
        if let mime = attachment.mimeType, mime.hasPrefix("video/") { return "video" }
        if let mime = attachment.mimeType, mime.hasPrefix("audio/") { return "waveform" }
        return "paperclip"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 10))
                    .foregroundStyle(attachment.state == .downloaded ? AppTheme.green : .secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(attachment.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        if let size = attachment.sizeBytes, size > 0 {
                            Text(String(format: "· %@", formatByteCount(size)))
                                .font(.system(size: 9))
                                .foregroundStyle(attachment.state == .downloaded ? .white.opacity(0.8) : .secondary)
                        }
                    }
                    stateContent
                }
                Spacer(minLength: 0)
            }
            if let error = localError {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = localMessage {
                Text(message)
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.green)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(0.06))
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var stateContent: some View {
        switch attachment.state {
        case .remote:
            HStack(spacing: 6) {
                Text("MMS attachment · not downloaded")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Button("Download", action: onDownload)
                    .buttonStyle(.link)
                    .font(.system(size: 9, weight: .semibold))
                    .disabled(!isOnline)
            }
        case .downloading:
            VStack(alignment: .leading, spacing: 3) {
                if attachment.progress > 0 || attachment.sizeBytes != nil {
                    ProgressView(value: min(max(attachment.progress, 0), 1))
                        .tint(AppTheme.green)
                } else {
                    ProgressView().controlSize(.mini)
                }
                HStack(spacing: 4) {
                    Text(progressText)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.link)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(AppTheme.danger)
                }
            }
        case .downloaded:
            HStack(spacing: 6) {
                Button("Open") { openAttachment() }
                    .buttonStyle(.link)
                    .font(.system(size: 9, weight: .semibold))
                Button("Save…") { saveAttachment() }
                    .buttonStyle(.link)
                    .font(.system(size: 9, weight: .semibold))
            }
        case .failed:
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: String(localized: "Failed: %@"), attachment.errorMessage ?? String(localized: "Download failed")))
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry", action: onRetry)
                    .buttonStyle(.link)
                    .font(.system(size: 9, weight: .semibold))
                    .disabled(!isOnline)
            }
        case .cancelled:
            HStack(spacing: 6) {
                Text("Download cancelled")
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.amber)
                Button("Retry", action: onRetry)
                    .buttonStyle(.link)
                    .font(.system(size: 9, weight: .semibold))
                    .disabled(!isOnline)
            }
        }
    }

    private var progressText: String {
        if let downloaded = attachment.downloadedBytes {
            if let total = attachment.sizeBytes, total > 0 {
                return String(format: String(localized: "%lld%% · %@ / %@"), Int((attachment.progress * 100).rounded()), formatByteCount(downloaded), formatByteCount(total))
            }
            return String(format: String(localized: "Downloading… %@"), formatByteCount(downloaded))
        }
        if attachment.progress > 0 {
            return String(format: String(localized: "Downloading… %lld%%"), Int((attachment.progress * 100).rounded()))
        }
        return String(localized: "Downloading attachment…")
    }

    private func openAttachment() {
        guard let path = attachment.localPath, !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            localError = String(localized: "The downloaded attachment is no longer available.")
            localMessage = nil
            return
        }
        localError = nil
        if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
            localError = String(localized: "Could not open the saved attachment.")
        }
    }

    private func saveAttachment() {
        guard let path = attachment.localPath, !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            localError = String(localized: "The downloaded attachment is no longer available.")
            localMessage = nil
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.displayName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: destination)
            localError = nil
            localMessage = String(format: String(localized: "Saved to %@"), destination.lastPathComponent)
        } catch {
            localError = String(format: String(localized: "Could not save: %@"), error.localizedDescription)
            localMessage = nil
        }
    }
}

// MARK: - Transfer row

private struct TransferRow: View {
    let record: PayloadTransferRecord
    let onCancel: () -> Void
    let onRetry: () -> Void

    private var directionText: String {
        record.direction == .send ? String(localized: "→ phone") : String(localized: "← Mac")
    }

    private var purposeLabel: String {
        switch record.purpose {
        case .share: return String(localized: "File transfer")
        case .clipboardFile: return String(localized: "Clipboard file")
        case .smsAttachment: return String(localized: "MMS attachment")
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: record.direction == .send ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(record.direction == .send ? AppTheme.green : AppTheme.amber)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(record.filename)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Text(directionText)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Spacer()
                    stateBadge
                }
                Text(subtitleText)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if record.state == .active || record.state == .queued {
                    if record.expectedBytes > 0 {
                        ProgressView(value: record.progressFraction)
                            .tint(AppTheme.green)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text(progressText)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if record.state == .failed {
                    Text(String(format: String(localized: "Error: %@"), record.errorMessage ?? String(localized: "Transfer failed")))
                        .font(.system(size: 9.5))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if record.state == .cancelled {
                    Text("Transfer cancelled; partial file cleaned up.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(AppTheme.amber)
                } else if record.state == .completed {
                    HStack(spacing: 5) {
                        if record.sha256 != nil {
                            Text("SHA-256 checksum verified")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.green)
                        }
                        if record.direction == .receive, let url = record.localURL {
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 9.5, weight: .semibold))
                        }
                    }
                } else if record.retryCount > 0 {
                    Text(String(format: String(localized: "Retry attempt %lld"), record.retryCount))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }

            if record.canCancel {
                Button("Cancel", action: onCancel)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            } else if record.canRetry && (record.state == .failed || record.state == .cancelled) {
                Button("Retry", action: onRetry)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }

    private var stateBadge: some View {
        Group {
            switch record.state {
            case .queued: StatusBadge(text: String(localized: "Queued"), color: AppTheme.amber)
            case .active: StatusBadge(text: String(localized: "Active"), color: AppTheme.green)
            case .completed: StatusBadge(text: String(localized: "Completed"), color: .green)
            case .failed: StatusBadge(text: String(localized: "Failed"), color: AppTheme.danger)
            case .cancelled: StatusBadge(text: String(localized: "Cancelled"), color: AppTheme.amber)
            }
        }
    }

    private var subtitleText: String {
        switch record.state {
        case .queued, .active:
            return String(format: String(localized: "%@ · %@"), purposeLabel, record.direction == .send ? String(localized: "sending to phone") : String(localized: "receiving from phone"))
        case .completed:
            return String(format: String(localized: "%@ · %@"), purposeLabel, formatByteCount(record.transferredBytes))
        case .failed:
            return String(format: String(localized: "%@ · %@"), purposeLabel, String(localized: "failed"))
        case .cancelled:
            return String(format: String(localized: "%@ · %@"), purposeLabel, String(localized: "cancelled"))
        }
    }

    private var progressText: String {
        if record.expectedBytes > 0 {
            return String(format: String(localized: "%lld%% of %@ · %@ transferred"), record.progressPercent, formatByteCount(record.expectedBytes), formatByteCount(record.transferredBytes))
        }
        return String(format: String(localized: "%@ transferred"), formatByteCount(record.transferredBytes))
    }
}
