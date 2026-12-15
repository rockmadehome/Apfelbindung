import SwiftUI

struct DeviceSwitcherList: View {
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var localization = LocalizationManager.shared
    var title: String? = nil
    var onSelect: ((Device) -> Void)?

    private var resolvedTitle: String {
        title ?? String(localized: "Devices")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(resolvedTitle.uppercased())
                .environment(\.locale, localization.locale)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .tracking(0.5)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            let devices = manager.selectableDevices
            if devices.isEmpty {
                Text("No devices found")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            } else {
                ForEach(devices, id: \.id) { device in
                    DeviceSwitcherRow(
                        device: device,
                        isSelected: manager.selectedDevice?.id == device.id
                    ) {
                        manager.selectDevice(device.id)
                        onSelect?(device)
                    }
                }
            }
        }
    }
}

private struct DeviceSwitcherRow: View {
    @ObservedObject var device: Device
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    private var status: String { connectionStateLabel(for: device) }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: iconForDeviceType(device.type))
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .frame(width: 20)
                    Circle()
                        .fill(connectionStateColor(for: device))
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(isSelected ? AppTheme.green : Color(nsColor: .controlBackgroundColor), lineWidth: 1))
                        .offset(x: 2, y: 2)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    Text(status)
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.82) : .secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if device.batteryLevel >= 0 {
                    HStack(spacing: 2) {
                        Image(systemName: batterySymbolName(level: device.batteryLevel, charging: device.batteryCharging))
                            .font(.system(size: 9))
                        Text(String(format: "%lld%%", min(max(device.batteryLevel, 0), 100)))
                            .font(.system(size: 9).monospacedDigit())
                    }
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : .secondary)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? AppTheme.green : (hovered ? Color.primary.opacity(0.06) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel({
            var parts = [device.name, status]
            if device.batteryLevel >= 0 {
                parts.append(String(format: String(localized: "battery %lld%%"), device.batteryLevel))
            }
            return parts.joined(separator: ", ")
        }())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Small device picker used inside settings/preferences panels to keep the
/// selected device consistent across all views.
struct SelectedDevicePicker: View {
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var localization = LocalizationManager.shared
    var label: String? = nil

    private var resolvedLabel: String {
        label ?? String(localized: "Device")
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(resolvedLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Picker(resolvedLabel, selection: Binding(
                get: { manager.selectedDevice?.id ?? "" },
                set: { manager.selectDevice($0) }
            )) {
                let devices = manager.selectableDevices
                if devices.isEmpty {
                    Text("No devices").tag("")
                } else {
                    ForEach(devices, id: \.id) { device in
                        Text(String(format: String(localized: "%@ — %@"), device.name, connectionStateLabel(for: device)))
                            .tag(device.id)
                    }
                }
            }
            .labelsHidden()
            .frame(maxWidth: 280)
            .accessibilityLabel("Selected device")
            .environment(\.locale, localization.locale)
        }
    }
}
