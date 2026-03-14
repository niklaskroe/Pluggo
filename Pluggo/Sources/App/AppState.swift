import Foundation

/// A placeholder representing a loaded plugin in the chain.
/// Will be replaced with a real AVAudioUnit-backed model later.
struct PluginSlot: Identifiable {
    let id: UUID
    var name: String
    var manufacturer: String
    var isEnabled: Bool
    var isSelected: Bool

    init(id: UUID = UUID(), name: String, manufacturer: String, isEnabled: Bool = true, isSelected: Bool = false) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.isEnabled = isEnabled
        self.isSelected = isSelected
    }
}

/// Central app state - will be backed by audio engine later.
@MainActor
class AppState: ObservableObject {
    @Published var plugins: [PluginSlot] = [
        PluginSlot(name: "Neural DSP Archetype", manufacturer: "Neural DSP", isSelected: true),
        PluginSlot(name: "Strymon Iridium", manufacturer: "Strymon"),
        PluginSlot(name: "OwnHammer IR Loader", manufacturer: "OwnHammer", isEnabled: false),
    ]
    @Published var selectedPluginID: UUID? = nil
    @Published var inputDeviceName: String = "Focusrite Scarlett 2i2"
    @Published var outputDeviceName: String = "Focusrite Scarlett 2i2"
    @Published var isEngineRunning: Bool = false
    @Published var isRecording: Bool = false
    @Published var isMetronomeOn: Bool = false
    @Published var bpm: Double = 120
    @Published var inputLevel: Float = 0.0
    @Published var outputLevel: Float = 0.0
}
