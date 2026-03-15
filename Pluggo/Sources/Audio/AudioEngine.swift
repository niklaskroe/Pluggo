import AVFoundation
import CoreAudio
import Foundation
import os.log

private let logger = Logger(subsystem: "dev.pluggo", category: "AudioEngine")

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

/// Drives AVAudioEngine.
///
/// Graph (no plugins):  inputNode(mono) → inputMixer(stereo) → mainMixerNode → outputNode
/// Graph (with plugins): inputNode(mono) → inputMixer(stereo) → plugin[0] → … → plugin[n] → mainMixerNode → outputNode
///
/// inputMixer performs the mono→stereo upmix so plugins always receive a stereo signal.
/// NOT @MainActor so tap callbacks run without Swift 6 actor-isolation asserts on the audio thread.
final class AudioEngine: ObservableObject {
    @MainActor @Published private(set) var isRunning = false
    @MainActor @Published private(set) var lastError: AudioEngineError?
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0

    // Volume control — used by AppState for mute. Exposed on mainMixerNode.
    var masterVolume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    var desiredInputDeviceID: AudioDeviceID?
    var desiredOutputDeviceID: AudioDeviceID?

    /// Buffer size in frames. Applied to the input AUHAL before engine start.
    var desiredBufferSize: UInt32 = 256

    @MainActor private(set) var pluginOrder: [UUID] = []
    @MainActor private var pluginNodes: [UUID: AVAudioUnit] = [:]

    // Persists across engine rebuilds; re-attached in buildGraph().
    // Performs mono→stereo upmix so the plugin chain always sees stereo.
    // Exposed so the Tuner can install a tap on the clean mono input signal.
    let inputMixer = AVAudioMixerNode()

    private var engine = AVAudioEngine()

    nonisolated init() {}

    // MARK: - Start / Stop

    @MainActor
    func start() {
        guard !isRunning else { return }
        logger.debug("start()")
        buildGraph()
        do {
            try engine.start()
            isRunning = true
            lastError = nil
            installTap()
            logFormats()
        } catch {
            logger.error("start failed: \(error)")
            lastError = .engineStartFailed(error)
        }
    }

    @MainActor
    func stop() {
        guard isRunning else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        inputLevel = 0
        outputLevel = 0
    }

    // MARK: - Graph

    @MainActor
    private func buildGraph() {
        engine = AVAudioEngine()

        // Attach inputMixer and all plugin nodes
        engine.attach(inputMixer)
        for node in pluginNodes.values { engine.attach(node) }

        // Connect the chain. inputNode is accessed only here, after the engine is fresh.
        connectChain()

        // Apply desired input device before start
        if let deviceID = desiredInputDeviceID, let au = engine.inputNode.audioUnit {
            applyDevice(deviceID, on: au, label: "input")
        }
        // Apply desired buffer size
        if let au = engine.inputNode.audioUnit {
            applyBufferSize(desiredBufferSize, on: au)
        }
    }

    @MainActor
    private func connectChain() {
        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }

        // inputNode → inputMixer: explicit mono format to avoid silent 4ch→2ch negotiation failure.
        // inputMixer then upmixes to stereo for the plugin chain.
        let hwFormat = engine.inputNode.inputFormat(forBus: 0)
        let monoFormat = AVAudioFormat(standardFormatWithSampleRate: hwFormat.sampleRate, channels: 1)!
        engine.connect(engine.inputNode, to: inputMixer, fromBus: 0, toBus: 0, format: monoFormat)

        if nodes.isEmpty {
            // inputMixer → mainMixerNode
            engine.connect(inputMixer, to: engine.mainMixerNode, format: nil)
            logger.debug("connectChain: inputNode → inputMixer → mainMixerNode (\(hwFormat.sampleRate)Hz)")
        } else {
            // inputMixer → plugin[0]
            engine.connect(inputMixer, to: nodes[0], format: nil)
            // plugin[i] → plugin[i+1]
            for i in 0..<(nodes.count - 1) {
                engine.connect(nodes[i], to: nodes[i + 1], format: nil)
            }
            // plugin[last] → mainMixerNode
            engine.connect(nodes[nodes.count - 1], to: engine.mainMixerNode, format: nil)
            logger.debug("connectChain: inputNode → inputMixer → \(nodes.count) plugin(s) → mainMixerNode")
        }
    }

    // MARK: - Plugin chain management

    @MainActor
    func insertPlugin(id: UUID, description: AUPluginDescription) async {
        struct Box: @unchecked Sendable { let value: AVAudioUnit }
        do {
            let box = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Box, Error>) in
                AVAudioUnit.instantiate(with: description.componentDescription, options: []) { avUnit, error in
                    if let error { cont.resume(throwing: error) }
                    else if let avUnit { cont.resume(returning: Box(value: avUnit)) }
                    else { cont.resume(throwing: AudioEngineError.pluginLoadFailed(description.name)) }
                }
            }
            let avUnit = box.value
            engine.attach(avUnit)
            pluginNodes[id] = avUnit
            pluginOrder.append(id)

            if isRunning {
                // Reconnect the chain live — without stopping the engine.
                // This avoids killing out-of-process AUv3 XPC view bridges (e.g. UA plugins).
                reconnectChainLive()
            } else {
                restart()
            }
        } catch {
            lastError = .pluginLoadFailed(description.name)
        }
    }

    /// Reconnects all nodes in the graph while the engine keeps running.
    /// Tears down existing connections from inputMixer onward, then rebuilds.
    @MainActor
    private func reconnectChainLive() {
        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }

        // Disconnect everything downstream of inputMixer.
        engine.disconnectNodeOutput(inputMixer)
        for node in nodes { engine.disconnectNodeOutput(node) }

        // Reconnect the full chain.
        if nodes.isEmpty {
            engine.connect(inputMixer, to: engine.mainMixerNode, format: nil)
        } else {
            engine.connect(inputMixer, to: nodes[0], format: nil)
            for i in 0..<(nodes.count - 1) {
                engine.connect(nodes[i], to: nodes[i + 1], format: nil)
            }
            engine.connect(nodes[nodes.count - 1], to: engine.mainMixerNode, format: nil)
        }
        logger.debug("reconnectChainLive: \(nodes.count) plugin(s) in chain")
    }

    @MainActor
    func removePlugin(id: UUID) {
        guard let node = pluginNodes[id] else { return }
        pluginOrder.removeAll { $0 == id }
        pluginNodes.removeValue(forKey: id)
        let wasRunning = isRunning
        if wasRunning { stop() }
        engine.detach(node)
        if wasRunning { start() }
    }

    @MainActor
    func setPluginEnabled(id: UUID, enabled: Bool) {
        pluginNodes[id]?.auAudioUnit.shouldBypassEffect = !enabled
    }

    /// Returns the live AVAudioUnit node for a given plugin slot ID.
    /// Used by the UI to pass the node to AUEditorView for view controller hosting.
    @MainActor
    func pluginNode(for id: UUID) -> AVAudioUnit? {
        pluginNodes[id]
    }

    @MainActor
    func reorderPlugins(ids: [UUID]) {
        guard ids.sorted(by: { $0.uuidString < $1.uuidString }) ==
              pluginOrder.sorted(by: { $0.uuidString < $1.uuidString }) else { return }
        pluginOrder = ids
        restart()
    }

    // MARK: - Device selection

    @MainActor
    func setInputDevice(_ device: AudioDevice) throws {
        desiredInputDeviceID = device.id
        restart()
    }

    @MainActor
    func setOutputDevice(_ device: AudioDevice) throws {
        desiredOutputDeviceID = device.id
        // Output device follows system default; no AUHAL change needed.
    }

    // MARK: - Helpers

    @MainActor
    private func restart() {
        let wasRunning = isRunning
        if wasRunning { stop() }
        if wasRunning { start() }
    }

    private func applyDevice(_ deviceID: AudioDeviceID, on au: AudioUnit, label: String) {
        var id = deviceID
        let status = AudioUnitSetProperty(
            au,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status == noErr {
            logger.debug("applyDevice[\(label)]: set to \(deviceID)")
        } else {
            logger.error("applyDevice[\(label)]: failed status=\(status)")
        }
    }

    private func applyBufferSize(_ frames: UInt32, on au: AudioUnit) {
        var size = frames
        let status = AudioUnitSetProperty(
            au,
            kAudioDevicePropertyBufferFrameSize,
            kAudioUnitScope_Global,
            0,
            &size,
            UInt32(MemoryLayout<UInt32>.size)
        )
        if status == noErr {
            logger.debug("applyBufferSize: set to \(frames) frames")
        } else {
            logger.error("applyBufferSize: failed status=\(status)")
        }
    }

    // MARK: - Level metering

    private func installTap() {
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.inputLevel = buffer.rmsLevel(channel: 0)
        }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.outputLevel = buffer.rmsLevel(channel: 0)
        }
    }

    @MainActor
    private func logFormats() {
        let inFmt = engine.inputNode.outputFormat(forBus: 0)
        let outFmt = engine.outputNode.inputFormat(forBus: 0)
        let mixFmt = engine.mainMixerNode.outputFormat(forBus: 0)
        logger.debug("formats — input: \(inFmt.sampleRate)Hz \(inFmt.channelCount)ch | mixer: \(mixFmt.sampleRate)Hz \(mixFmt.channelCount)ch | output: \(outFmt.sampleRate)Hz \(outFmt.channelCount)ch")
        if let au = engine.inputNode.audioUnit {
            var deviceID: AudioDeviceID = 0
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            AudioUnitGetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID, &size)
            logger.debug("inputNode AUHAL device: \(deviceID)")
        }
    }
}

// MARK: - AVAudioPCMBuffer helpers

private extension AVAudioPCMBuffer {
    func rmsLevel(channel: Int) -> Float {
        guard let data = floatChannelData,
              channel < Int(format.channelCount),
              frameLength > 0 else { return 0 }
        let buf = data[channel]
        var sum: Float = 0
        for i in 0..<Int(frameLength) { sum += buf[i] * buf[i] }
        return min(sqrt(sum / Float(frameLength)) * 4, 1.0)
    }
}
