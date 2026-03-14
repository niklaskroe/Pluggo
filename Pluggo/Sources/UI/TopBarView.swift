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
                .frame(width: 6, height: 24)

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

    // Peak hold
    @State private var peak: Float = 0
    @State private var peakTimer: Timer?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // Track background
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.12))

                // Level fill - green → yellow → red gradient as it rises
                RoundedRectangle(cornerRadius: 2)
                    .fill(meterGradient)
                    .frame(height: geo.size.height * CGFloat(level))
                    .animation(.linear(duration: 0.04), value: level)

                // Peak hold tick
                if peak > 0.01 {
                    Rectangle()
                        .fill(peakColor)
                        .frame(height: 2)
                        .offset(y: -(geo.size.height * CGFloat(peak) - 1))
                        .animation(.linear(duration: 0.04), value: peak)
                }
            }
        }
        .onChange(of: level) { _, newLevel in
            if newLevel >= peak {
                peak = newLevel
                peakTimer?.invalidate()
                peakTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                    Task { @MainActor in
                        withAnimation(.easeOut(duration: 0.4)) { self.peak = 0 }
                    }
                }
            }
        }
    }

    private var meterGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: color.opacity(0.9), location: 0),
                .init(color: color.opacity(0.9), location: 0.7),
                .init(color: .yellow.opacity(0.9), location: 0.85),
                .init(color: .red.opacity(0.9), location: 1.0),
            ],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    private var peakColor: Color {
        peak > 0.85 ? .red : (peak > 0.7 ? .yellow : color)
    }
}
