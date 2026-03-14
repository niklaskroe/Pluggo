import AVFoundation
import CoreAudio
import Foundation

/// Errors that can occur during audio engine operation.
enum AudioEngineError: LocalizedError {
    case engineStartFailed(Error)
    case deviceNotFound

    var errorDescription: String? {
        switch self {
        case .engineStartFailed(let e): return "Engine failed to start: \(e.localizedDescription)"
        case .deviceNotFound: return "The selected audio device could not be found."
        }
    }
}

/// Drives AVAudioEngine: input → (plugin chain) → output.
/// Intentionally NOT @MainActor so tap callbacks can run without
/// Swift 6 actor-isolation checks on the real-time audio thread.
final class AudioEngine: ObservableObject {
    // Published properties.
    // isRunning / lastError are only mutated from @MainActor methods so they're safe.
    // inputLevel / outputLevel are written directly from the real-time audio tap and
    // are bridged through AppState with .receive(on: RunLoop.main) before any UI use.
    @MainActor @Published private(set) var isRunning = false
    @MainActor @Published private(set) var lastError: AudioEngineError?
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0

    private var engine = AVAudioEngine()
    private let engineQueue = DispatchQueue(label: "dev.pluggo.engine", qos: .userInteractive)

    let inputMixer = AVAudioMixerNode()
    let outputMixer = AVAudioMixerNode()

    // MARK: - Start / Stop

    @MainActor
    func start() {
        guard !isRunning else { return }
        buildGraph()
        do {
            try engine.start()
            isRunning = true
            lastError = nil
            startMetering()
        } catch {
            lastError = .engineStartFailed(error)
            isRunning = false
        }
    }

    @MainActor
    func stop() {
        guard isRunning else { return }
        stopMetering()
        engine.stop()
        isRunning = false
    }

    // MARK: - Graph

    @MainActor
    private func buildGraph() {
        if engine.isRunning { engine.stop() }
        engine = AVAudioEngine()
        engine.attach(inputMixer)
        engine.attach(outputMixer)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        engine.connect(inputNode, to: inputMixer, format: format)
        engine.connect(inputMixer, to: outputMixer, format: format)
        engine.connect(outputMixer, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    // MARK: - Device selection

    @MainActor
    func setInputDevice(_ device: AudioDevice) throws {
        try setCoreAudioDevice(device.id, selector: kAudioHardwarePropertyDefaultInputDevice)
        if isRunning { stop(); start() }
    }

    @MainActor
    func setOutputDevice(_ device: AudioDevice) throws {
        try setCoreAudioDevice(device.id, selector: kAudioHardwarePropertyDefaultOutputDevice)
        if isRunning { stop(); start() }
    }

    private func setCoreAudioDevice(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) throws {
        var mutableID = deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &mutableID
        )
        guard status == noErr else { throw AudioEngineError.deviceNotFound }
    }

    // MARK: - Level metering

    private func startMetering() {
        // These closures run on AVAudioEngine's real-time audio thread.
        // inputLevel / outputLevel are plain (non-actor-isolated) @Published vars,
        // so we can write them directly here without any actor hop.
        // AppState bridges them with .receive(on: RunLoop.main) before SwiftUI sees them.
        let inputFormat = inputMixer.outputFormat(forBus: 0)
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            let level = buffer.rmsLevel(channel: 0)
            self?.inputLevel = level
        }

        let outputFormat = outputMixer.outputFormat(forBus: 0)
        outputMixer.installTap(onBus: 0, bufferSize: 1024, format: outputFormat) { [weak self] buffer, _ in
            let level = buffer.rmsLevel(channel: 0)
            self?.outputLevel = level
        }
    }

    private func stopMetering() {
        inputMixer.removeTap(onBus: 0)
        outputMixer.removeTap(onBus: 0)
        inputLevel = 0
        outputLevel = 0
    }
}

// MARK: - AVAudioPCMBuffer level helper

private extension AVAudioPCMBuffer {
    func rmsLevel(channel: Int) -> Float {
        guard let data = floatChannelData,
              channel < Int(format.channelCount),
              frameLength > 0 else { return 0 }
        let channelData = data[channel]
        let frameCount = Int(frameLength)
        var sum: Float = 0
        for i in 0..<frameCount {
            let sample = channelData[i]
            sum += sample * sample
        }
        return min(sqrt(sum / Float(frameCount)) * 4, 1.0)
    }
}
