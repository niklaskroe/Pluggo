import AVFoundation
import CoreAudio
import Foundation

/// Errors that can occur during audio engine operation.
enum AudioEngineError: LocalizedError {
    case engineStartFailed(Error)
    case deviceNotFound
    case formatMismatch

    var errorDescription: String? {
        switch self {
        case .engineStartFailed(let e): return "Engine failed to start: \(e.localizedDescription)"
        case .deviceNotFound: return "The selected audio device could not be found."
        case .formatMismatch: return "Audio format mismatch between nodes."
        }
    }
}

/// Drives AVAudioEngine: input → (plugin chain) → output.
/// Plugin nodes will be inserted between inputMixerNode and outputMixerNode.
@MainActor
final class AudioEngine: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0
    @Published private(set) var lastError: AudioEngineError?

    private let engine = AVAudioEngine()
    private var inputTap: AVAudioNodeTapBlock?
    private var outputTap: AVAudioNodeTapBlock?
    private var levelTimer: Timer?

    // Mixer nodes bookend the plugin chain.
    // Future AU nodes will be inserted between these.
    let inputMixer = AVAudioMixerNode()
    let outputMixer = AVAudioMixerNode()

    init() {
        setupGraph()
    }

    // MARK: - Graph setup

    private func setupGraph() {
        engine.attach(inputMixer)
        engine.attach(outputMixer)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        // Input → inputMixer → outputMixer → mainMixer → output
        engine.connect(inputNode, to: inputMixer, format: format)
        engine.connect(inputMixer, to: outputMixer, format: format)
        engine.connect(outputMixer, to: engine.mainMixerNode, format: format)

        engine.prepare()
    }

    // MARK: - Start / Stop

    func start() {
        guard !isRunning else { return }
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

    func stop() {
        guard isRunning else { return }
        stopMetering()
        engine.stop()
        isRunning = false
    }

    // MARK: - Device selection

    /// Set the system input device by CoreAudio DeviceID.
    func setInputDevice(_ device: AudioDevice) throws {
        try setDevice(device.id, scope: kAudioDevicePropertyScopeInput)
    }

    /// Set the system output device by CoreAudio DeviceID.
    func setOutputDevice(_ device: AudioDevice) throws {
        try setDevice(device.id, scope: kAudioDevicePropertyScopeOutput)
    }

    private func setDevice(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) throws {
        // AVAudioEngine uses the system default device; we set it via CoreAudio
        let selector: AudioObjectPropertySelector = scope == kAudioDevicePropertyScopeInput
            ? kAudioHardwarePropertyDefaultInputDevice
            : kAudioHardwarePropertyDefaultOutputDevice

        var mutableID = deviceID
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &mutableID
        )
        guard status == noErr else { throw AudioEngineError.deviceNotFound }

        // Reconnect the graph to pick up the new format
        if isRunning {
            stop()
            setupGraph()
            start()
        } else {
            setupGraph()
        }
    }

    // MARK: - Level metering

    private func startMetering() {
        // Install a tap on the input mixer to measure input level
        let inputFormat = inputMixer.outputFormat(forBus: 0)
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            let level = buffer.rmsLevel(channel: 0)
            Task { @MainActor [weak self] in
                self?.inputLevel = level
            }
        }

        // Install a tap on the output mixer to measure output level
        let outputFormat = outputMixer.outputFormat(forBus: 0)
        outputMixer.installTap(onBus: 0, bufferSize: 1024, format: outputFormat) { [weak self] buffer, _ in
            let level = buffer.rmsLevel(channel: 0)
            Task { @MainActor [weak self] in
                self?.outputLevel = level
            }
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
    /// RMS level for a given channel, normalised to 0.0–1.0.
    func rmsLevel(channel: Int) -> Float {
        guard let data = floatChannelData, channel < Int(format.channelCount), frameLength > 0 else {
            return 0
        }
        let channelData = data[channel]
        let frameCount = Int(frameLength)
        var sum: Float = 0
        for i in 0..<frameCount {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameCount))
        // Convert to a rough 0–1 range (clamp at 1)
        return min(rms * 4, 1.0)
    }
}
