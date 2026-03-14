import Foundation
import Combine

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

/// Central app state - owns the audio engine and device manager.
@MainActor
class AppState: ObservableObject {
    // MARK: - Audio subsystems
    let engine = AudioEngine()
    let deviceManager = AudioDeviceManager()

    // MARK: - Plugin chain
    @Published var plugins: [PluginSlot] = []
    @Published var selectedPluginID: UUID? = nil

    // MARK: - Bridged from AudioEngine
    @Published var isEngineRunning: Bool = false
    @Published var inputLevel: Float = 0.0
    @Published var outputLevel: Float = 0.0

    // MARK: - Bridged from AudioDeviceManager
    @Published var selectedInputDevice: AudioDevice? = nil
    @Published var selectedOutputDevice: AudioDevice? = nil

    // MARK: - Transport
    @Published var isRecording: Bool = false
    @Published var isMetronomeOn: Bool = false
    @Published var bpm: Double = 120
    @Published var isMuted: Bool = false {
        didSet { engine.outputMixer.outputVolume = isMuted ? 0 : 1 }
    }

    private var cancellables = Set<AnyCancellable>()

    init() {
        // Bridge engine state → AppState
        engine.$isRunning
            .receive(on: RunLoop.main)
            .assign(to: &$isEngineRunning)
        engine.$inputLevel
            .receive(on: RunLoop.main)
            .assign(to: &$inputLevel)
        engine.$outputLevel
            .receive(on: RunLoop.main)
            .assign(to: &$outputLevel)

        // Pick up default devices once the manager has enumerated them
        deviceManager.$defaultInputDevice
            .compactMap { $0 }
            .first()
            .assign(to: &$selectedInputDevice)
        deviceManager.$defaultOutputDevice
            .compactMap { $0 }
            .first()
            .assign(to: &$selectedOutputDevice)
    }

    // MARK: - Engine control

    func startEngine() {
        engine.start()
    }

    func stopEngine() {
        engine.stop()
    }

    func selectInputDevice(_ device: AudioDevice) {
        do {
            try engine.setInputDevice(device)
            selectedInputDevice = device
        } catch {
            print("[Pluggo] Failed to set input device: \(error)")
        }
    }

    func selectOutputDevice(_ device: AudioDevice) {
        do {
            try engine.setOutputDevice(device)
            selectedOutputDevice = device
        } catch {
            print("[Pluggo] Failed to set output device: \(error)")
        }
    }
}
