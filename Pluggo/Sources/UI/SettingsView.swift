import SwiftUI

// MARK: - Settings window root
//
// Rendered by SwiftUI's Settings scene — produces a standard macOS preferences
// window with a toolbar tab bar (icon + label, accent on selection), exactly
// like Calendar, Safari, Xcode, etc.

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        TabView {
            AppearanceSettingsPane()
                .tabItem { Label("Appearance", systemImage: "paintbrush") }
                .environmentObject(state)

            AudioSettingsPane()
                .tabItem { Label("Audio", systemImage: "waveform") }
                .environmentObject(state)

            ControlsSettingsPane()
                .tabItem { Label("Controls", systemImage: "keyboard") }
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettingsPane: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Picker("Theme:", selection: $state.appearanceMode) {
                ForEach(AppState.AppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
        }
        .formStyle(.columns)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 420, height: 120)
    }
}

// MARK: - Audio

private struct AudioSettingsPane: View {
    @EnvironmentObject var state: AppState

    private var dm: AudioDeviceManager { state.deviceManager }

    var body: some View {
        Form {
            Picker("Input:", selection: $state.selectedInputDevice) {
                ForEach(dm.inputDevices) { device in
                    Text(device.name).tag(Optional(device))
                }
            }
            .onChange(of: state.selectedInputDevice) { _, device in
                if let device { state.selectInputDevice(device) }
            }

            Picker("Output:", selection: $state.selectedOutputDevice) {
                ForEach(dm.outputDevices) { device in
                    Text(device.name).tag(Optional(device))
                }
            }
            .onChange(of: state.selectedOutputDevice) { _, device in
                if let device { state.selectOutputDevice(device) }
            }

            Divider()

            Picker("Buffer size:", selection: $state.bufferSize) {
                ForEach(AppState.availableBufferSizes, id: \.self) { size in
                    Text("\(size) frames").tag(size)
                }
            }

            LabeledContent("") {
                Text(latencyLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.columns)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 420, height: 240)
    }

    private var latencyLabel: String {
        let ms = Double(state.bufferSize) / 44100.0 * 1000.0
        return String(format: "Approximately %.1f ms round-trip latency", ms)
    }
}

// MARK: - Controls

private struct ControlsSettingsPane: View {
    private let bindings: [(action: String, shortcut: String)] = [
        ("Mute / Unmute",            "⌘M"),
        ("Toggle Metronome",         "⌘T"),
        ("Start / Stop Record",      "⌘R"),
        ("Open Tuner",               "⌘U"),
        ("Add Plugin",               "⌘N"),
        ("Remove Selected Plugin",   "⌫"),
        ("Bypass Selected Plugin",   "⌘B"),
        ("Restart Audio Engine",     "⌘⇧R"),
    ]

    var body: some View {
        Form {
            ForEach(bindings, id: \.action) { binding in
                LabeledContent(binding.action) {
                    Text(binding.shortcut)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            LabeledContent("") {
                Text("Custom key bindings are not yet configurable.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.columns)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 420, height: 360)
    }
}
