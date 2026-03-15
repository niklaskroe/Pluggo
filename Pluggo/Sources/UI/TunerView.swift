import SwiftUI

// MARK: - Tuner popover root

struct TunerPopoverView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        TunerBarView(pitch: state.tunerPitch)
            .frame(width: 260, height: 110)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
    }
}

// MARK: - Horizontal bar

private struct TunerBarView: View {
    let pitch: Tuner.Pitch

    @State private var displayCents: Double = 0

    var body: some View {
        VStack(spacing: 10) {
            // Note name + octave
            noteLabel
                .frame(maxWidth: .infinity)

            // Bar track
            GeometryReader { geo in
                let trackW = geo.size.width
                let centre = trackW / 2
                let travel = trackW / 2
                let offset = CGFloat(displayCents / 50) * travel

                ZStack {
                    // Track
                    Capsule()
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: trackW, height: 6)

                    // Centre mark
                    Rectangle()
                        .fill(Color.secondary.opacity(0.4))
                        .frame(width: 1.5, height: 14)

                    // Indicator pill
                    if pitch.isClear {
                        Capsule()
                            .fill(barColor)
                            .frame(width: 15, height: 14)
                            .offset(x: offset)
                    }
                }
                .position(x: centre, y: geo.size.height / 2)
            }
            .frame(height: 20)

            // Cents readout
            Text(pitch.isClear ? centsString : "")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(height: 13)
        }
        .onChange(of: pitch.cents) { _, newValue in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                displayCents = pitch.isClear ? max(-50, min(50, newValue)) : 0
            }
        }
    }

    private var noteLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(pitch.isClear ? pitch.note : "-")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(barColor)
            if pitch.isClear {
                Text("\(pitch.octave)")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var barColor: Color {
        guard pitch.isClear else { return .secondary }
        return abs(pitch.cents) < 5 ? .green : .primary
    }

    private var centsString: String {
        let c = Int(pitch.cents.rounded())
        return c == 0 ? "± 0¢" : (c > 0 ? "+\(c)¢" : "\(c)¢")
    }
}
