import AVFoundation
import CoreAudio
import Foundation

/// Errors that can occur during audio engine operation.
enum AudioEngineError: LocalizedError {
    case engineStartFailed(Error)
    case deviceNotFound
    case pluginLoadFailed(String)

    var errorDescription: String? {
        switch self {
        case .engineStartFailed(let e): return "Engine failed to start: \(e.localizedDescription)"
        case .deviceNotFound: return "The selected audio device could not be found."
        case .pluginLoadFailed(let name): return "Failed to load plugin: \(name)"
        }
    }
}

/// Drives AVAudioEngine: inputMixer → [plugin chain] → outputMixer → mainMixer.
/// Intentionally NOT @MainActor so tap callbacks can run without
/// Swift 6 actor-isolation checks on the real-time audio thread.
final class AudioEngine: ObservableObject {
    // isRunning / lastError only mutated from @MainActor methods.
    // inputLevel / outputLevel written from audio thread — bridged via .receive(on:) in AppState.
    @MainActor @Published private(set) var isRunning = false
    @MainActor @Published private(set) var lastError: AudioEngineError?
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0

    private var engine = AVAudioEngine()

    let inputMixer = AVAudioMixerNode()
    let outputMixer = AVAudioMixerNode()

    // Ordered list of plugin slot IDs currently in the chain
    @MainActor private(set) var pluginOrder: [UUID] = []
    // Maps slot ID → loaded AVAudioUnit node
    @MainActor private var pluginNodes: [UUID: AVAudioUnit] = [:]

    nonisolated init() {}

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

        // Re-attach any existing plugin nodes
        for node in pluginNodes.values { engine.attach(node) }

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        engine.connect(inputNode, to: inputMixer, format: format)
        rebuildChain(format: format)
        engine.prepare()
    }

    /// Reconnects the full chain: inputMixer → plugins (in order) → outputMixer → mainMixer.
    @MainActor
    private func rebuildChain(format: AVAudioFormat? = nil) {
        let fmt = format ?? inputMixer.outputFormat(forBus: 0)

        // Disconnect outputMixer from downstream first
        engine.disconnectNodeOutput(outputMixer)

        // Disconnect inputMixer from whatever was downstream
        engine.disconnectNodeOutput(inputMixer)

        // Disconnect all plugin nodes from downstream
        for node in pluginNodes.values {
            engine.disconnectNodeOutput(node)
        }

        // Build the ordered node sequence
        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }

        if nodes.isEmpty {
            engine.connect(inputMixer, to: outputMixer, format: fmt)
        } else {
            engine.connect(inputMixer, to: nodes[0], format: fmt)
            for i in 0..<(nodes.count - 1) {
                engine.connect(nodes[i], to: nodes[i + 1], format: fmt)
            }
            engine.connect(nodes[nodes.count - 1], to: outputMixer, format: fmt)
        }

        engine.connect(outputMixer, to: engine.mainMixerNode, format: fmt)
    }

    // MARK: - Plugin chain management

    /// Asynchronously instantiates an AVAudioUnit and inserts it at the end of the chain.
    @MainActor
    func insertPlugin(id: UUID, description: AUPluginDescription) async {
        let componentDescription = description.componentDescription

        // AVAudioUnit is not Sendable; box it to satisfy Swift 6 across the continuation boundary.
        struct Box: @unchecked Sendable { let value: AVAudioUnit }

        do {
            let box = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Box, Error>) in
                AVAudioUnit.instantiate(with: componentDescription, options: []) { avUnit, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let avUnit {
                        continuation.resume(returning: Box(value: avUnit))
                    } else {
                        continuation.resume(throwing: AudioEngineError.pluginLoadFailed(description.name))
                    }
                }
            }
            let avUnit = box.value

            engine.attach(avUnit)
            pluginNodes[id] = avUnit
            pluginOrder.append(id)

            let wasRunning = isRunning
            if wasRunning { stopMetering(); engine.stop() }
            rebuildChain()
            if wasRunning {
                try engine.start()
                startMetering()
            }

        } catch {
            await MainActor.run {
                self.lastError = .pluginLoadFailed(description.name)
            }
        }
    }

    /// Removes a plugin node from the chain and detaches it from the engine.
    @MainActor
    func removePlugin(id: UUID) {
        guard let node = pluginNodes[id] else { return }

        let wasRunning = isRunning
        if wasRunning { stopMetering(); engine.stop() }

        pluginOrder.removeAll { $0 == id }
        pluginNodes.removeValue(forKey: id)
        engine.detach(node)

        rebuildChain()

        if wasRunning {
            do {
                try engine.start()
                startMetering()
            } catch {
                lastError = .engineStartFailed(error)
                isRunning = false
            }
        }
    }

    /// Bypasses or unbypasses a plugin node.
    @MainActor
    func setPluginEnabled(id: UUID, enabled: Bool) {
        pluginNodes[id]?.auAudioUnit.shouldBypassEffect = !enabled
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
        let inputFormat = inputMixer.outputFormat(forBus: 0)
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.inputLevel = buffer.rmsLevel(channel: 0)
        }
        let outputFormat = outputMixer.outputFormat(forBus: 0)
        outputMixer.installTap(onBus: 0, bufferSize: 1024, format: outputFormat) { [weak self] buffer, _ in
            self?.outputLevel = buffer.rmsLevel(channel: 0)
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
