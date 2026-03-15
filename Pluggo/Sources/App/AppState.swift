import AppKit
import Foundation
import Combine

/// A plugin loaded in the chain, backed by an AUPluginDescription.
struct PluginSlot: Identifiable {
    let id: UUID
    var name: String
    var manufacturer: String
    var isEnabled: Bool
    var isSelected: Bool
    var auDescription: AUPluginDescription?

    init(id: UUID = UUID(), name: String, manufacturer: String,
         isEnabled: Bool = true, isSelected: Bool = false,
         auDescription: AUPluginDescription? = nil) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.isEnabled = isEnabled
        self.isSelected = isSelected
        self.auDescription = auDescription
    }
}

/// Central app state - owns the audio engine and device manager.
@MainActor
class AppState: ObservableObject {
    // MARK: - Audio subsystems
    let engine = AudioEngine()
    let deviceManager = AudioDeviceManager()
    let pluginScanner = AUPluginScanner()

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
    @Published var isMetronomeOn: Bool = false {
        didSet {
            if isMetronomeOn { metronome.start(bpm: bpm, timeSignature: metronomeTimeSignature, sound: metronomeSound) }
            else { metronome.stop() }
        }
    }
    @Published var bpm: Double = 120 {
        didSet {
            if isMetronomeOn {
                metronome.start(bpm: bpm, timeSignature: metronomeTimeSignature, sound: metronomeSound)
            }
        }
    }

    // MARK: - Metronome settings
    enum TimeSignature: String, CaseIterable, Identifiable {
        case none  = "None"
        case two   = "2/4"
        case three = "3/4"
        case four  = "4/4"
        case five  = "5/4"
        case six   = "6/8"
        var id: String { rawValue }
        var beats: Int {
            switch self {
            case .none:  return 1
            case .two:   return 2
            case .three: return 3
            case .four:  return 4
            case .five:  return 5
            case .six:   return 6
            }
        }
    }

    enum ClickSound: String, CaseIterable, Identifiable {
        case beep   = "Beep"
        case wood   = "Wood"
        case stick  = "Stick"
        case hihat  = "Hi-Hat"
        var id: String { rawValue }
    }

    @Published var metronomeTimeSignature: TimeSignature = .four {
        didSet { if isMetronomeOn { metronome.start(bpm: bpm, timeSignature: metronomeTimeSignature, sound: metronomeSound) } }
    }
    @Published var metronomeSound: ClickSound = .beep {
        didSet { if isMetronomeOn { metronome.start(bpm: bpm, timeSignature: metronomeTimeSignature, sound: metronomeSound) } }
    }
    @Published var metronomeVolume: Float = 0.8 {
        didSet { metronome.volume = metronomeVolume }
    }

    let metronome = Metronome()
    let tuner     = Tuner()

    // MARK: - Tuner

    @Published var isTunerOn: Bool = false {
        didSet {
            if isTunerOn {
                let sr = engine.inputMixer.outputFormat(forBus: 0).sampleRate
                tuner.start(inputMixer: engine.inputMixer, sampleRate: sr > 0 ? sr : 44100)
            } else {
                tuner.stop()
                tunerPitch = Tuner.Pitch(frequency: 0, note: "-", octave: 0, cents: 0, isClear: false)
            }
        }
    }
    @Published var tunerPitch: Tuner.Pitch = Tuner.Pitch(frequency: 0, note: "-", octave: 0, cents: 0, isClear: false)

    @Published var isMuted: Bool = false {
        didSet { engine.masterVolume = isMuted ? 0 : 1 }
    }

    // MARK: - Appearance
    enum AppearanceMode: String, CaseIterable {
        case system = "System"
        case light  = "Light"
        case dark   = "Dark"
    }

    @Published var appearanceMode: AppearanceMode = .system {
        didSet { applyAppearance() }
    }

    private func applyAppearance() {
        switch appearanceMode {
        case .system: NSApp.appearance = nil
        case .light:  NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:   NSApp.appearance = NSAppearance(named: .darkAqua)
        }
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

        // Forward tuner pitch updates to published property
        tuner.onPitchUpdate = { [weak self] pitch in
            self?.tunerPitch = pitch
        }

        // Pick up default devices once the manager has enumerated them.
        // Also propagate to the engine so the correct device is used on first start.
        deviceManager.$defaultInputDevice
            .compactMap { $0 }
            .first()
            .sink { [weak self] (device: AudioDevice) in
                guard let self else { return }
                self.selectedInputDevice = device
                // Pre-configure engine with the default input device before start
                self.engine.desiredInputDeviceID = device.id
            }
            .store(in: &cancellables)
        deviceManager.$defaultOutputDevice
            .compactMap { $0 }
            .first()
            .sink { [weak self] (device: AudioDevice) in
                guard let self else { return }
                self.selectedOutputDevice = device
                self.engine.desiredOutputDeviceID = device.id
            }
            .store(in: &cancellables)
    }

    // MARK: - Plugin chain

    func addPlugin(_ description: AUPluginDescription) {
        let slot = PluginSlot(
            name: description.name,
            manufacturer: description.manufacturer,
            auDescription: description
        )
        plugins.append(slot)
        selectedPluginID = slot.id
        Task {
            await engine.insertPlugin(id: slot.id, description: description)
        }
    }

    func removePlugin(id: UUID) {
        engine.removePlugin(id: id)
        plugins.removeAll { $0.id == id }
        if selectedPluginID == id { selectedPluginID = plugins.last?.id }
    }

    func movePlugins(from source: IndexSet, to destination: Int) {
        plugins.move(fromOffsets: source, toOffset: destination)
        engine.reorderPlugins(ids: plugins.map(\.id))
    }

    func setPluginEnabled(id: UUID, enabled: Bool) {
        engine.setPluginEnabled(id: id, enabled: enabled)
        if let i = plugins.firstIndex(where: { $0.id == id }) {
            plugins[i].isEnabled = enabled
        }
    }

    func startEngine() {
        engine.start()
        pluginScanner.scan()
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

    // MARK: - Buffer size

    /// Available buffer sizes (frames). Standard power-of-two values.
    static let availableBufferSizes: [UInt32] = [64, 128, 256, 512, 1024, 2048]

    @Published var bufferSize: UInt32 = 256 {
        didSet {
            engine.desiredBufferSize = bufferSize
            // Restart so the new buffer size is applied to the AUHAL
            stopEngine()
            startEngine()
        }
    }
}
