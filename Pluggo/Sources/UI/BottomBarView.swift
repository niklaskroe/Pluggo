import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            // Left: BPM + Metronome
            HStack(spacing: 12) {
                // Metronome toggle
                TransportButton(
                    icon: "metronome",
                    label: "Metro",
                    isActive: state.isMetronomeOn
                ) {
                    state.isMetronomeOn.toggle()
                }

                // BPM control
                HStack(spacing: 6) {
                    Button(action: { state.bpm = max(20, state.bpm - 1) }) {
                        Image(systemName: "minus")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Text(String(format: "%.0f", state.bpm))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .frame(minWidth: 36)

                    Button(action: { state.bpm = min(300, state.bpm + 1) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Text("BPM")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)

            Spacer()

            // Center: Record
            HStack(spacing: 16) {
                TransportButton(
                    icon: state.isRecording ? "stop.circle.fill" : "record.circle",
                    label: state.isRecording ? "Stop" : "Record",
                    isActive: state.isRecording,
                    activeColor: .red
                ) {
                    state.isRecording.toggle()
                }
            }

            Spacer()

            // Right: Tuner
            HStack(spacing: 12) {
                TransportButton(
                    icon: "tuningfork",
                    label: "Tuner",
                    isActive: false
                ) {
                    // open tuner
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 44)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

struct TransportButton: View {
    let icon: String
    let label: String
    var isActive: Bool = false
    var activeColor: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                Text(label)
                    .font(.system(size: 9))
            }
            .foregroundStyle(isActive ? activeColor : .secondary)
            .frame(minWidth: 36)
        }
        .buttonStyle(.plain)
    }
}
