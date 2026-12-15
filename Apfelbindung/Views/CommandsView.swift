import SwiftUI
import AppKit
import Combine

struct CommandsView: View {
    @ObservedObject var device: Device
    @ObservedObject var config = Config.shared
    @State private var commands: [RunCommand] = RunCommandStore.shared.all
    @State private var editorRequest: CommandEditorRequest?
    @State private var pendingDeletion: RunCommand?
    @State private var statusMessage: String?
    @State private var isStatusError = false
    @State private var mockSelectedCommandId: String = ""
    @State private var mockStatus: String?
    @State private var mockStatusIsError = false

    private var plugin: RunCommandPlugin? {
        device.plugins["runcommand"] as? RunCommandPlugin
    }

    private var runCommandsSupported: Bool {
        device.isPluginSupported("runcommand")
    }

    private var isPairedAndConnected: Bool {
        device.connectionState == .paired
            && Config.shared.isPaired(deviceId: device.id)
            && device.kdeConn?.running == true
    }

    private var canSimulateMock: Bool {
        plugin != nil && runCommandsSupported && isPairedAndConnected
    }

    private var selectedMockCommand: RunCommand? {
        commands.first { $0.id == mockSelectedCommandId }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !runCommandsSupported {
                        BannerView(
                            icon: "nosign",
                            title: String(localized: "Not supported"),
                            message: device.unsupportedFeatureMessage,
                            tint: AppTheme.amber
                        )
                    }
                    if plugin == nil {
                        BannerView(
                            icon: "exclamationmark.triangle.fill",
                            title: String(localized: "Run Commands plugin disabled"),
                            message: String(format: String(localized: "Commands can still be managed here, but they are not announced to %@ until the Run Commands plugin is enabled in Settings > Plugins."), device.name),
                            tint: AppTheme.amber
                        )
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 14) {
                        commandListCard
                        outputSection
                    }
                    mockPhoneRequestCard
                    BannerView(
                        icon: "info.circle",
                        title: String(localized: "Confirmation and safety"),
                        message: String(localized: "Commands marked with confirmation never run until you explicitly allow them on the Mac. A command sent from the phone runs the executable directly with its arguments, without shell interpolation; unknown commands are rejected."),
                        tint: AppTheme.green
                    )
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isStatusError ? AppTheme.danger : AppTheme.green)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .tint(AppTheme.green)
        .onAppear {
            commands = RunCommandStore.shared.all
            reconcileMockSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: RunCommandStore.didChangeNotification)) { _ in
            commands = RunCommandStore.shared.all
            reconcileMockSelection()
        }
        .onChange(of: commands.map(\.id)) { _, _ in
            reconcileMockSelection()
        }
        .sheet(item: $editorRequest) { request in
            CommandEditorView(existing: request.existing) { saved in
                commands = RunCommandStore.shared.all
                statusMessage = request.existing == nil ? String(format: String(localized: "Added command “%@”."), saved.name) : String(format: String(localized: "Updated command “%@”."), saved.name)
                isStatusError = false
            }
        }
        .alert("Delete command?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let command = pendingDeletion {
                    deleteCommand(command)
                }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text(String(format: String(localized: "“%@” will no longer be announced to paired devices."), pendingDeletion?.name ?? ""))
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remote commands")
                    .font(.system(size: 19, weight: .bold))
                Text(String(format: String(localized: "Commands are announced to %@ and executed with Process without shell interpolation."), device.name))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("+ New Command") {
                editorRequest = CommandEditorRequest(existing: nil)
            }
            .controlSize(.regular)
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.green)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var commandListCard: some View {
        CardView(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Configured commands")
                        .font(.system(size: 12, weight: .semibold))
                    if !commands.isEmpty {
                        StatusBadge(text: String(commands.count), color: AppTheme.green)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                Divider()

                if commands.isEmpty {
                    EmptyStatePane(
                        icon: "terminal",
                        title: String(localized: "No commands yet"),
                        message: String(localized: "Create a command with its executable path, arguments, and whether Mac confirmation is required.")
                    )
                    .frame(minHeight: 180)
                } else {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        CommandListRow(
                            command: command,
                            onEdit: { editorRequest = CommandEditorRequest(existing: command) },
                            onDelete: { pendingDeletion = command }
                        )
                        if index < commands.count - 1 {
                            Divider().padding(.leading, 12)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var outputSection: some View {
        if !runCommandsSupported {
            UnsupportedFeatureCard(
                title: String(localized: "Last command output"),
                message: device.unsupportedFeatureMessage,
                systemImage: "terminal.fill"
            )
        } else if let plugin {
            RunCommandOutputCard(device: device, plugin: plugin)
        } else {
            CardView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Last command output")
                        .font(.system(size: 13, weight: .semibold))
                    Text(String(format: String(localized: "Enable Run Commands for %@ to announce the list, receive run requests, and show exit codes, stdout and stderr."), device.name))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var mockPhoneRequestCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Mock phone request")
                                .font(.system(size: 13, weight: .semibold))
                            if !runCommandsSupported {
                                StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                            }
                        }
                        Text("Simulates a Run Commands request from the paired phone using the same path as Android. Use it to test without a phone.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let plugin, plugin.isRunning {
                        StatusBadge(text: String(localized: "Running…"), color: AppTheme.green)
                    }
                }

                if !runCommandsSupported {
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                } else if !canSimulateMock {
                    Text("Mock requests require a paired, connected device with Run Commands enabled.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if commands.isEmpty {
                        Text("No commands configured yet. Create a sample command to simulate a phone request.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            Picker("Command", selection: $mockSelectedCommandId) {
                                ForEach(commands) { command in
                                    Text(command.name).tag(command.id)
                                }
                            }
                            .frame(maxWidth: 280)
                            .accessibilityLabel(String(localized: "Command"))
                            Button("Simulate request") {
                                simulateMockRequest()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.green)
                            .disabled(selectedMockCommand == nil)
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Safe sample") { addSampleCommand(requiresConfirmation: false) }
                        Button("Confirmation sample") { addSampleCommand(requiresConfirmation: true) }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                if let mockStatus {
                    Text(mockStatus)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(mockStatusIsError ? AppTheme.danger : AppTheme.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func reconcileMockSelection() {
        if commands.contains(where: { $0.id == mockSelectedCommandId }) { return }
        mockSelectedCommandId = commands.first?.id ?? ""
    }

    private func simulateMockRequest() {
        mockStatus = nil
        mockStatusIsError = false
        guard runCommandsSupported else {
            mockStatus = device.unsupportedFeatureMessage
            mockStatusIsError = true
            return
        }
        guard let plugin else {
            mockStatus = String(localized: "Mock requests require a paired, connected device with Run Commands enabled.")
            mockStatusIsError = true
            return
        }
        guard isPairedAndConnected else {
            mockStatus = String(localized: "Mock requests require a paired, connected device with Run Commands enabled.")
            mockStatusIsError = true
            return
        }
        guard let command = selectedMockCommand else {
            mockStatus = String(localized: "No commands configured yet. Create a sample command to simulate a phone request.")
            mockStatusIsError = true
            return
        }
        // Same request packet and handler path as KDE Connect Android RunCommandPlugin.
        let packet = NetworkPacket(
            type: RunCommandPacketCodec.requestType,
            body: ["key": AnyCodable(command.id)]
        )
        plugin.handle(packet: packet)
        mockStatus = String(localized: "Simulated request sent.")
        mockStatusIsError = false
    }

    private func addSampleCommand(requiresConfirmation: Bool) {
        mockStatus = nil
        mockStatusIsError = false
        let executable = "/bin/echo"
        let arguments = requiresConfirmation ? ["Confirmado"] : ["Hola desde Apfelbindung"]
        if let existing = commands.first(where: {
            $0.executable == executable
                && $0.arguments == arguments
                && $0.requiresConfirmation == requiresConfirmation
        }) {
            mockSelectedCommandId = existing.id
            return
        }
        let name = requiresConfirmation
            ? String(localized: "Sample echo (confirmation)")
            : String(localized: "Sample echo")
        if let existing = commands.first(where: { $0.name == name && $0.arguments == arguments }) {
            mockSelectedCommandId = existing.id
            return
        }
        let result = RunCommandStore.shared.add(
            name: name,
            executable: executable,
            arguments: arguments,
            requiresConfirmation: requiresConfirmation
        )
        switch result {
        case .success(let saved):
            commands = RunCommandStore.shared.all
            mockSelectedCommandId = saved.id
        case .failure:
            mockStatus = String(localized: "Could not add sample command.")
            mockStatusIsError = true
        }
    }

    private func deleteCommand(_ command: RunCommand) {
        if RunCommandStore.shared.remove(id: command.id) {
            commands = RunCommandStore.shared.all
            statusMessage = String(format: String(localized: "Deleted command “%@”."), command.name)
            isStatusError = false
        } else {
            statusMessage = String(format: String(localized: "Could not delete command “%@”."), command.name)
            isStatusError = true
        }
    }
}

private struct CommandEditorRequest: Identifiable {
    let id = UUID()
    let existing: RunCommand?
}

private struct CommandListRow: View {
    let command: RunCommand
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var invocation: String {
        let args = command.arguments.joined(separator: " ")
        return args.isEmpty ? command.executable : "\(command.executable) \(args)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(AppTheme.greenSoft)
                    .frame(width: 28, height: 28)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.green)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(command.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(invocation)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                if command.requiresConfirmation {
                    Text("Requires explicit confirmation on the Mac")
                        .font(.system(size: 9))
                        .foregroundStyle(AppTheme.amber)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 5) {
                StatusBadge(
                    text: command.requiresConfirmation ? String(localized: "Confirm") : String(localized: "Safe"),
                    color: command.requiresConfirmation ? AppTheme.amber : .green
                )
                HStack(spacing: 2) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(format: String(localized: "Edit %@"), command.name))
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.danger)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(format: String(localized: "Delete %@"), command.name))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct RunCommandOutputCard: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: RunCommandPlugin

    private var result: RunCommandOutcome? { plugin.lastResult }

    private var commandName: String {
        guard let result else { return "—" }
        return RunCommandStore.shared.command(withId: result.commandId)?.name ?? result.commandId
    }

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last command output")
                            .font(.system(size: 13, weight: .semibold))
                        Text(result == nil
                             ? String(format: String(localized: "No command has run for %@ yet"), device.name)
                             : String(format: String(localized: "%@ · %@"), commandName, device.name))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if plugin.isRunning {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.small).scaleEffect(0.7)
                            Text("Running…")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    } else if let result {
                        exitBadge(result)
                    } else {
                        StatusBadge(text: String(localized: "No output"), color: .secondary)
                    }
                }

                if let pending = plugin.pendingConfirmation {
                    BannerView(
                        icon: "exclamationmark.shield.fill",
                        title: String(format: String(localized: "Awaiting confirmation: “%@”"), pending.commandName),
                        message: String(localized: "A confirmation dialog is open for this command. It will not execute until you explicitly allow it."),
                        tint: AppTheme.amber
                    )
                }

                if let result {
                    if result.outputText.isEmpty {
                        Text(result.succeeded ? String(localized: "(no output)") : String(format: String(localized: "Command failed with exit code %d."), Int(result.exitCode)))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.softBackground))
                    } else {
                        ScrollView {
                            Text(result.outputText)
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 90, maxHeight: 180)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.softBackground))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                    }

                    if !result.stderr.isEmpty {
                        Divider()
                        HStack {
                            Text("Error output")
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            StatusBadge(text: String(localized: "stderr"), color: AppTheme.danger)
                        }
                        Text(result.stderr)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(AppTheme.danger)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if result.truncated {
                        Text(String(format: String(localized: "Output was truncated to %lld KB per stream."), RunCommandLimits.maxOutputBytesPerStream / 1024))
                            .font(.system(size: 9.5))
                            .foregroundStyle(AppTheme.amber)
                    }
                    if result.timedOut {
                        Text(String(format: String(localized: "Command timed out after %llds and was terminated."), result.timeoutSeconds))
                            .font(.system(size: 9.5))
                            .foregroundStyle(AppTheme.danger)
                    }
                    if result.cancelled {
                        Text("The run request was denied or cancelled; nothing was executed.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(AppTheme.amber)
                    }
                } else {
                    Text("Nothing is executed from this preview. Runs happen only from the phone or after you confirm a pending request.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                }
            }
        }
    }

    private func exitBadge(_ result: RunCommandOutcome) -> some View {
        Group {
            if result.cancelled {
                StatusBadge(text: String(localized: "Cancelled"), color: AppTheme.amber)
            } else if result.timedOut {
                StatusBadge(text: String(format: String(localized: "Timed out · exit %d"), Int(result.exitCode)), color: AppTheme.danger)
            } else if result.succeeded {
                StatusBadge(text: String(format: String(localized: "exit %d"), Int(result.exitCode)), color: .green)
            } else {
                StatusBadge(text: String(format: String(localized: "exit %d"), Int(result.exitCode)), color: AppTheme.danger)
            }
        }
    }
}

struct RunCommandConfirmationSheet: View {
    let pending: RunCommandPendingConfirmation
    let deviceName: String
    let onDeny: () -> Void
    let onAllow: () -> Void
    @ObservedObject var localization = LocalizationManager.shared

    private var command: RunCommand? {
        RunCommandStore.shared.command(withId: pending.commandId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(AppTheme.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: String(localized: "Execute “%@”?"), pending.commandName))
                        .font(.system(size: 15, weight: .semibold))
                    Text(String(format: String(localized: "Requested by %@ %@"), deviceName, localizedRelativeDate(pending.requestedAt)))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if let command {
                VStack(alignment: .leading, spacing: 3) {
                    Text(command.executable)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    if !command.arguments.isEmpty {
                        Text(command.arguments.joined(separator: " "))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.softBackground))
            } else {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "Command no longer configured"),
                    message: String(localized: "Allowing will not execute anything; the request will be reported as not configured."),
                    tint: AppTheme.amber
                )
            }

            Text("This command is marked as requiring confirmation. It will not run until you explicitly allow it on this Mac.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let command, !command.requiresConfirmation {
                Text("Note: the command is no longer marked for confirmation in the current list, but it still requires explicit approval for this pending request.")
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.amber)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Deny") { onDeny() }
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
                Button("Allow & Execute") { onAllow() }
                    .controlSize(.regular)
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.danger)
            }
        }
        .padding(20)
        .frame(width: 460)
        .environment(\.locale, localization.locale)
    }
}

// MARK: - Global pending confirmation monitor

struct PendingCommandRequest: Identifiable, Equatable {
    let deviceId: String
    let deviceName: String
    let pending: RunCommandPendingConfirmation

    var id: String {
        "\(deviceId)|\(pending.commandId)|\(pending.requestedAt.timeIntervalSince1970)"
    }
}

/// Watches RunCommandPlugin instances across all paired devices so a pending
/// destructive confirmation is surfaced regardless of the selected device or
/// current tab. Never auto-allows; only explicit user actions resolve it.
@MainActor
final class PendingCommandCenter: ObservableObject {
    static let shared = PendingCommandCenter()

    @Published var pending: PendingCommandRequest?

    private var cancellables = Set<AnyCancellable>()
    private var pluginSubscriptions: [String: (plugin: RunCommandPlugin, cancellable: AnyCancellable)] = [:]
    private var refreshScheduled = false

    private init() {
        DeviceManager.shared.$devices
            .receive(on: RunLoop.main)
            .sink { [weak self] devices in
                self?.refreshSubscriptions(devices)
            }
            .store(in: &cancellables)

        Config.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.scheduleRefresh()
            }
            .store(in: &cancellables)
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshSubscriptions(DeviceManager.shared.devices)
        }
    }

    private func refreshSubscriptions(_ devices: [String: Device]) {
        var activeIds = Set<String>()
        for (id, device) in devices {
            guard let plugin = device.plugins["runcommand"] as? RunCommandPlugin else { continue }
            activeIds.insert(id)
            if let existing = pluginSubscriptions[id], existing.plugin === plugin {
                continue
            }
            let cancellable = plugin.$pendingConfirmation
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.recompute()
                }
            pluginSubscriptions[id] = (plugin, cancellable)
        }
        for id in Array(pluginSubscriptions.keys) where !activeIds.contains(id) {
            pluginSubscriptions.removeValue(forKey: id)
        }
        recompute()
    }

    private func recompute() {
        var next: PendingCommandRequest?
        for device in DeviceManager.shared.selectableDevices {
            guard let plugin = device.plugins["runcommand"] as? RunCommandPlugin,
                  let pending = plugin.pendingConfirmation else { continue }
            next = PendingCommandRequest(deviceId: device.id, deviceName: device.name, pending: pending)
            break
        }
        if pending != next {
            pending = next
        }
    }

    func confirm(allow: Bool) {
        guard let current = pending,
              let plugin = DeviceManager.shared.devices[current.deviceId]?.plugins["runcommand"] as? RunCommandPlugin else {
            pending = nil
            return
        }
        _ = plugin.confirmPending(allow: allow)
        recompute()
    }
}

// MARK: - Command editor

private struct CommandArgumentEntry: Identifiable {
    let id = UUID()
    var value: String
}

private struct CommandEditorView: View {
    let existing: RunCommand?
    let onSaved: (RunCommand) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var localization = LocalizationManager.shared

    @State private var name: String
    @State private var executable: String
    @State private var arguments: [CommandArgumentEntry]
    @State private var requiresConfirmation: Bool
    @State private var errorMessage: String?

    init(existing: RunCommand?, onSaved: @escaping (RunCommand) -> Void) {
        self.existing = existing
        self.onSaved = onSaved
        _name = State(initialValue: existing?.name ?? "")
        _executable = State(initialValue: existing?.executable ?? "")
        _arguments = State(initialValue: (existing?.arguments ?? []).map { CommandArgumentEntry(value: $0) })
        _requiresConfirmation = State(initialValue: existing?.requiresConfirmation ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? String(localized: "New command") : String(localized: "Edit command"))
                .font(.system(size: 16, weight: .bold))

            VStack(alignment: .leading, spacing: 4) {
                Text("Name")
                    .font(.system(size: 11, weight: .medium))
                TextField("e.g. Play / pause music", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Command name")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Executable")
                    .font(.system(size: 11, weight: .medium))
                TextField("/usr/bin/osascript or ~/bin/script", text: $executable)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityLabel("Command executable")
                Text("Use an absolute path or ~/…; no shell is used.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Arguments")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button("+ Add Argument") {
                        arguments.append(CommandArgumentEntry(value: ""))
                    }
                    .controlSize(.small)
                }
                if arguments.isEmpty {
                    Text("No arguments.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach($arguments) { $entry in
                                HStack(spacing: 6) {
                                    TextField("Argument", text: $entry.value)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11, design: .monospaced))
                                    Button {
                                        arguments.removeAll { $0.id == entry.id }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(AppTheme.danger)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove argument")
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }
            }

            Toggle("Requires explicit confirmation on the Mac before running", isOn: $requiresConfirmation)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existing == nil ? String(localized: "Add Command") : String(localized: "Save Changes")) { save() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.green)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 440)
        .environment(\.locale, localization.locale)
    }

    private func save() {
        let command = RunCommand(
            id: existing?.id ?? UUID().uuidString,
            name: name,
            executable: executable,
            arguments: arguments.map { $0.value },
            requiresConfirmation: requiresConfirmation
        )
        let result: Result<RunCommand, RunCommandStoreError>
        if existing == nil {
            result = RunCommandStore.shared.add(command)
        } else {
            result = RunCommandStore.shared.update(command)
        }
        switch result {
        case .success(let saved):
            errorMessage = nil
            onSaved(saved)
            dismiss()
        case .failure(let error):
            errorMessage = commandErrorMessage(error)
        }
    }

    private func commandErrorMessage(_ error: RunCommandStoreError) -> String {
        switch error {
        case .validation(let validation):
            switch validation {
            case .emptyId: return String(localized: "Command id is empty.")
            case .invalidId: return String(localized: "Command id contains invalid characters.")
            case .emptyName: return String(localized: "Name is required.")
            case .nameTooLong(let limit): return String(format: String(localized: "Name is too long (maximum %lld bytes)."), limit)
            case .nullByteInName: return String(localized: "Name cannot contain a null byte.")
            case .emptyExecutable: return String(localized: "Executable path is required.")
            case .nullByteInExecutable: return String(localized: "Executable path cannot contain a null byte.")
            case .executableTooLong(let limit): return String(format: String(localized: "Executable path is too long (maximum %lld bytes)."), limit)
            case .invalidExecutablePath: return String(localized: "Executable must be an absolute path (for example /usr/bin/osascript) or start with ~/.")
            case .tooManyArguments(let limit): return String(format: String(localized: "Too many arguments (maximum %lld)."), limit)
            case .nullByteInArgument(let index): return String(format: String(localized: "Argument %lld cannot contain a null byte."), index + 1)
            case .argumentTooLong(let index, let limit): return String(format: String(localized: "Argument %lld is too long (maximum %lld bytes)."), index + 1, limit)
            case .argumentsTooLarge(let limit): return String(format: String(localized: "Arguments are too large in total (maximum %lld bytes)."), limit)
            }
        case .duplicateId:
            return String(localized: "A command with this id already exists.")
        case .notFound:
            return String(localized: "This command no longer exists in the list.")
        case .tooManyCommands(let limit):
            return String(format: String(localized: "Too many commands (maximum %lld)."), limit)
        case .persistenceFailed(let message):
            return String(format: String(localized: "Could not save commands: %@"), message)
        }
    }
}
