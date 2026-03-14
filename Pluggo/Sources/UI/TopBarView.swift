import SwiftUI

struct TopBarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            // App icon / title - aligns with sidebar
            HStack(spacing: 8) {
                Image(systemName: "guitars.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                Text("Pluggo")
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .frame(width: 220)

            Divider().frame(height: 20)

            // Input device picker
            DevicePickerView(
                label: "IN",
                selectedDevice: state.selectedInputDevice,
                devices: state.deviceManager.inputDevices,
                level: state.inputLevel,
                color: .green
            ) { device in
                state.selectInputDevice(device)
            }

            Divider().frame(height: 20)

            // Output device picker
            DevicePickerView(
                label: "OUT",
                selectedDevice: state.selectedOutputDevice,
                devices: state.deviceManager.outputDevices,
                level: state.outputLevel,
                color: .blue
            ) { device in
                state.selectOutputDevice(device)
            }

            Spacer()

            // Engine start/stop
            Button(action: {
                if state.isEngineRunning { state.stopEngine() } else { state.startEngine() }
            }) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.isEngineRunning ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                    Text(state.isEngineRunning ? "Running" : "Stopped")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .frame(height: 44)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct DevicePickerView: View {
    let label: String
    let selectedDevice: AudioDevice?
    let devices: [AudioDevice]
    let level: Float
    let color: Color
    let onSelect: (AudioDevice) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(1)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 24, alignment: .leading)

            LevelMeterView(level: level, color: color)
                .frame(width: 4, height: 20)

            Menu {
                ForEach(devices) { device in
                    Button(device.name) { onSelect(device) }
                }
                if devices.isEmpty {
                    Text("No devices found").foregroundStyle(.secondary)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedDevice?.name ?? "Select device")
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 160, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 14)
    }
}

struct LevelMeterView: View {
    let level: Float  // 0.0 - 1.0
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.15))
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.85))
                    .frame(height: geo.size.height * CGFloat(level))
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
    }
}
