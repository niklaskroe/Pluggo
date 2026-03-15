import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject var state: AppState
    @State private var showingTuner = false

    var body: some View {
        HStack(spacing: 0) {
            // Left: Metronome + BPM
            MetronomeSection()
                .padding(.horizontal, 16)

            Spacer()

            // Right: Tuner
            HStack(spacing: 12) {
                Button {
                    state.isTunerOn.toggle()
                    showingTuner = state.isTunerOn
                } label: {
                    Image(systemName: "tuningfork")
                        .font(.system(size: 15))
                        .foregroundStyle(state.isTunerOn ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showingTuner, arrowEdge: .top) {
                    TunerPopoverView()
                        .environmentObject(state)
                }
                .onChange(of: showingTuner) { _, newValue in
                    if !newValue { state.isTunerOn = false }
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

// MARK: - Metronome section

private struct MetronomeSection: View {
    @EnvironmentObject var state: AppState

    // Popover
    @State private var showingSettings = false

    // BPM inline editing
    @State private var isEditingBPM  = false
    @State private var bpmEditString = ""

    // Pendulum animation: flips between false/true each beat
    @State private var flipped = false

    var body: some View {
        HStack(spacing: 10) {
            // Metronome toggle — icon flips vertically on each beat
            Button {
                state.isMetronomeOn.toggle()
                if state.isMetronomeOn {
                    state.metronome.onBeat = { _ in
                        var t = Transaction()
                        t.disablesAnimations = true
                        withTransaction(t) { flipped.toggle() }
                    }
                } else {
                    state.metronome.onBeat = nil
                    flipped = false
                }
            } label: {
                Image(systemName: "metronome")
                    .font(.system(size: 15))
                    .scaleEffect(x: flipped ? -1 : 1, y: 1)
                    .foregroundStyle(state.isMetronomeOn ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 20)
            }
            .buttonStyle(.plain)

            // BPM control
            HStack(spacing: 5) {
                Button { state.bpm = max(20, state.bpm - 1) } label: {
                    Image(systemName: "minus").font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                // Double-click to edit inline
                Group {
                    if isEditingBPM {
                        TextField("", text: $bpmEditString)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .multilineTextAlignment(.center)
                            .frame(width: 44)
                            .textFieldStyle(.plain)
                            .onSubmit { commitBPM() }
                            .onExitCommand { isEditingBPM = false }
                    } else {
                        Text(String(format: "%.0f", state.bpm))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .frame(minWidth: 36)
                            .onTapGesture(count: 2) {
                                bpmEditString = String(format: "%.0f", state.bpm)
                                isEditingBPM = true
                            }
                    }
                }

                Button { state.bpm = min(300, state.bpm + 1) } label: {
                    Image(systemName: "plus").font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Text("BPM")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            // Gear — opens metronome settings popover
            Button {
                showingSettings.toggle()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingSettings, arrowEdge: .top) {
                MetronomeSettingsPopover()
                    .environmentObject(state)
            }
        }
    }

    private func commitBPM() {
        if let value = Double(bpmEditString) {
            state.bpm = min(300, max(20, value))
        }
        isEditingBPM = false
    }
}

// MARK: - Metronome settings popover

private struct MetronomeSettingsPopover: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Time signature
            PopoverRow(label: "Time") {
                Picker("", selection: $state.metronomeTimeSignature) {
                    ForEach(AppState.TimeSignature.allCases) { sig in
                        Text(sig.rawValue).tag(sig)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 80)
            }

            Divider().padding(.leading, 14)

            // Click sound
            PopoverRow(label: "Sound") {
                Picker("", selection: $state.metronomeSound) {
                    ForEach(AppState.ClickSound.allCases) { sound in
                        Text(sound.rawValue).tag(sound)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 80)
            }

            Divider().padding(.leading, 14)

            // Volume
            PopoverRow(label: "Volume") {
                Slider(value: $state.metronomeVolume, in: 0...1)
                    .frame(width: 80)
            }
        }
        .padding(.vertical, 6)
        .frame(width: 220)
    }
}

private struct PopoverRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Spacer()
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}

// MARK: - Transport button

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
