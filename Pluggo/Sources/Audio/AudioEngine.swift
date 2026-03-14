import AVFoundation
import CoreAudio
import Foundation
import os.log

private let logger = Logger(subsystem: "dev.pluggo", category: "AudioEngine")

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

    // outputMixer is the final mix point before mainMixerNode.
    // We removed inputMixer — inputNode connects directly into the chain
    // (or directly to outputMixer when no plugins are loaded).
    // Tapping outputMixer gives us the processed signal level.
    let outputMixer = AVAudioMixerNode()

    // Desired device IDs — applied to a fresh engine before start.
    // nil means use the system default.
    var desiredInputDeviceID: AudioDeviceID?
    var desiredOutputDeviceID: AudioDeviceID?

    // Ordered list of plugin slot IDs currently in the chain
    @MainActor private(set) var pluginOrder: [UUID] = []
    // Maps slot ID → loaded AVAudioUnit node
    @MainActor private var pluginNodes: [UUID: AVAudioUnit] = [:]

    nonisolated init() {}

    // MARK: - Start / Stop

    @MainActor
    func start() {
        logger.debug("start() called, isRunning=\(self.isRunning)")
        guard !isRunning else { return }
        buildGraph()
        do {
            try engine.start()
            isRunning = true
            lastError = nil
            startMetering()
            let inFmt = engine.inputNode.outputFormat(forBus: 0)
            let outFmt = engine.outputNode.inputFormat(forBus: 0)
            logger.debug("started — in: \(inFmt.sampleRate)Hz \(inFmt.channelCount)ch, out: \(outFmt.sampleRate)Hz \(outFmt.channelCount)ch")
            logger.debug("inputNode device: \(self.currentDeviceID(for: self.engine.inputNode)), outputNode device: \(self.currentDeviceID(for: self.engine.outputNode))")
            logger.debug("outputMixer.outputVolume=\(self.outputMixer.outputVolume) mainMixerNode.outputVolume=\(self.engine.mainMixerNode.outputVolume)")
        } catch {
            logger.error("start failed: \(error)")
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
        engine.attach(outputMixer)

        // Re-attach any existing plugin nodes
        for node in pluginNodes.values { engine.attach(node) }

        // Build chain WITHOUT touching inputNode yet — inputNode is lazily initialized
        // and accessing it before prepare() causes -10877 (FailedInitialization).
        // We connect inputNode after prepare() but before start().
        buildPluginChain()

        // prepare() allocates the AUHAL units with the system default device
        engine.prepare()

        // NOW connect inputNode — AUHAL is allocated, device context is established
        connectInputNode()

        // Override input device if requested
        applyDesiredDevices()
    }

    /// Connects inputNode into the front of the chain (or directly to outputMixer if no plugins).
    @MainActor
    private func connectInputNode() {
        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }
        let firstNode: AVAudioNode = nodes.first ?? outputMixer
        engine.connect(engine.inputNode, to: firstNode, format: nil)
        logger.debug("connectInputNode → \(type(of: firstNode))")
    }

    /// Reconnects only the plugin-to-plugin and plugin-to-outputMixer segments.
    /// Does NOT touch inputNode (call connectInputNode separately).
    @MainActor
    private func buildPluginChain() {
        engine.disconnectNodeOutput(outputMixer)
        for node in pluginNodes.values {
            engine.disconnectNodeOutput(node)
        }

        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }

        if !nodes.isEmpty {
            for i in 0..<(nodes.count - 1) {
                engine.connect(nodes[i], to: nodes[i + 1], format: nil)
            }
            engine.connect(nodes[nodes.count - 1], to: outputMixer, format: nil)
        }

        engine.connect(outputMixer, to: engine.mainMixerNode, format: nil)
    }

    /// Full chain reconnect for when engine is already running (plugin add/remove/reorder).
    @MainActor
    private func rebuildChain() {
        engine.disconnectNodeOutput(engine.inputNode)
        buildPluginChain()
        connectInputNode()
    }

    /// Applies the stored desired input/output device IDs to the AUHAL.
    /// Call this after engine.prepare() and before engine.start().
    /// Only the input device is forced — output uses the system default to avoid
    /// kAudioUnitErr_FailedInitialization (-10877) when both HAL units try to claim the same device.
    @MainActor
    private func applyDesiredDevices() {
        if let deviceID = desiredInputDeviceID, let au = engine.inputNode.audioUnit {
            logger.debug("applyDesiredDevices: input → \(deviceID)")
            applyDevice(deviceID, on: au, label: "input")
        }
        // Output device intentionally left at system default.
        // Setting both inputNode and outputNode to the same physical device
        // causes kAudioUnitErr_FailedInitialization (-10877) because each node
        // owns a separate AUHAL instance and they cannot both claim the same device.
    }

    private func applyDevice(_ deviceID: AudioDeviceID, on au: AudioUnit, label: String) {
        var mutableID = deviceID
        let status = AudioUnitSetProperty(
            au,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status == noErr {
            logger.debug("applyDevice[\(label)]: set to \(deviceID) OK")
        } else {
            logger.error("applyDevice[\(label)]: failed status=\(status) for device \(deviceID)")
        }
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

    /// Updates the chain order to match the given ID sequence and reconnects.
    @MainActor
    func reorderPlugins(ids: [UUID]) {
        guard ids.sorted(by: { $0.uuidString < $1.uuidString }) ==
              pluginOrder.sorted(by: { $0.uuidString < $1.uuidString }) else { return }
        pluginOrder = ids
        let wasRunning = isRunning
        if wasRunning { stopMetering(); engine.stop() }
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

    // MARK: - Device selection

    @MainActor
    func setInputDevice(_ device: AudioDevice) throws {
        logger.debug("setInputDevice: \(device.name) (id=\(device.id))")
        desiredInputDeviceID = device.id
        restartIfRunning()
    }

    /// Output device selection is intentionally a no-op at the AUHAL level.
    /// AVAudioEngine's outputNode uses the system default output device, which is
    /// correct behaviour — the user sets their preferred output in System Settings.
    /// Storing the selection for UI display purposes only.
    @MainActor
    func setOutputDevice(_ device: AudioDevice) throws {
        logger.debug("setOutputDevice (UI only, no AUHAL change): \(device.name) (id=\(device.id))")
        desiredOutputDeviceID = device.id
        // Do NOT restart — output follows system default; forcing it causes -10877.
    }

    /// Stops, rebuilds the graph (applying desired devices), and restarts.
    @MainActor
    private func restartIfRunning() {
        guard isRunning else { return }
        stopMetering()
        engine.stop()
        isRunning = false
        buildGraph()
        do {
            try engine.start()
            isRunning = true
            startMetering()
            let inFmt = engine.inputNode.outputFormat(forBus: 0)
            let outFmt = engine.outputNode.inputFormat(forBus: 0)
            logger.debug("restarted — in: \(inFmt.sampleRate)Hz \(inFmt.channelCount)ch, out: \(outFmt.sampleRate)Hz \(outFmt.channelCount)ch")
            logger.debug("inputNode device: \(self.currentDeviceID(for: self.engine.inputNode))")
            logger.debug("outputNode device: \(self.currentDeviceID(for: self.engine.outputNode))")
            logger.debug("outputMixer.outputVolume=\(self.outputMixer.outputVolume) mainMixerNode.outputVolume=\(self.engine.mainMixerNode.outputVolume)")
        } catch {
            logger.error("restart failed: \(error)")
            lastError = .engineStartFailed(error)
            isRunning = false
        }
    }

    private func setAudioUnitDevice(_ deviceID: AudioDeviceID, on au: AudioUnit) throws {
        var mutableID = deviceID
        let status = AudioUnitSetProperty(
            au,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        logger.debug("AudioUnitSetProperty status: \(status) (noErr=\(noErr))")
        guard status == noErr else { throw AudioEngineError.deviceNotFound }
    }

    private func currentDeviceID(for node: AVAudioNode) -> AudioDeviceID {
        let au: AudioUnit?
        if let inputNode = node as? AVAudioInputNode { au = inputNode.audioUnit }
        else if let outputNode = node as? AVAudioOutputNode { au = outputNode.audioUnit }
        else { return 0 }
        guard let au else { return 0 }
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioUnitGetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID, &size)
        return deviceID
    }

    // MARK: - Level metering

    private func startMetering() {
        var n = 0
        outputMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            let level = buffer.rmsLevel(channel: 0)
            self.inputLevel = level
            self.outputLevel = level
            n += 1
            if n % 10 == 0 {
                // Peak across all channels to catch any signal regardless of downmix
                var peak: Float = 0
                if let data = buffer.floatChannelData {
                    for ch in 0..<Int(buffer.format.channelCount) {
                        for i in 0..<Int(buffer.frameLength) {
                            let v = abs(data[ch][i])
                            if v > peak { peak = v }
                        }
                    }
                }
                logger.debug("outputMixerTap[\(n)]: ch=\(buffer.format.channelCount) frames=\(buffer.frameLength) peak=\(peak) rms=\(level)")
            }
        }
    }

    private func stopMetering() {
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
