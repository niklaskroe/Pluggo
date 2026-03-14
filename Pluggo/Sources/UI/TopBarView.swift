import SwiftUI

struct TopBarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            // App icon / drag handle area
            HStack(spacing: 8) {
                Image(systemName: "guitars.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                Text("Pluggo")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16)
            .frame(width: 220) // aligns with sidebar width

            Divider()
                .frame(height: 20)

            // Input device
            DevicePickerView(
                label: "IN",
                deviceName: state.inputDeviceName,
                level: state.inputLevel,
                color: .green
            )

            Divider()
                .frame(height: 20)

            // Output device
            DevicePickerView(
                label: "OUT",
                deviceName: state.outputDeviceName,
                level: state.outputLevel,
                color: .blue
            )

            Spacer()

            // Engine status
            HStack(spacing: 6) {
                Circle()
                    .fill(state.isEngineRunning ? Color.green : Color.red)
                    .frame(width: 7, height: 7)
                Text(state.isEngineRunning ? "Running" : "Stopped")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 44)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

struct DevicePickerView: View {
    let label: String
    let deviceName: String
    let level: Float
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(1)
                .frame(width: 20)

            LevelMeterView(level: level, color: color)
                .frame(width: 4, height: 20)

            Button(action: { /* open device picker */ }) {
                HStack(spacing: 4) {
                    Text(deviceName)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 160, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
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
            }
        }
    }
}
