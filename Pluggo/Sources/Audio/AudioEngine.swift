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

    let inputMixer = AVAudioMixerNode()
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
            logger.debug("inputNode device: \(self.currentDeviceID(for: self.engine.inputNode))")
            logger.debug("outputNode device: \(self.currentDeviceID(for: self.engine.outputNode))")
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
        engine.attach(inputMixer)
        engine.attach(outputMixer)

        // Re-attach any existing plugin nodes
        for node in pluginNodes.values { engine.attach(node) }

        // Connect with nil format — let AVAudioEngine negotiate hardware formats automatically.
        // Specifying a format before the engine is running risks getting 0-channel or mismatched formats.
        engine.connect(engine.inputNode, to: inputMixer, format: nil)
        rebuildChain()

        // Apply desired devices BEFORE starting.
        // Must be done after prepare() so the AUHAL is allocated but before start().
        engine.prepare()
        applyDesiredDevices()
    }

    /// Applies the stored desired input/output device IDs to the AUHAL.
    /// Call this after engine.prepare() and before engine.start().
    @MainActor
    private func applyDesiredDevices() {
        if let deviceID = desiredInputDeviceID, let au = engine.inputNode.audioUnit {
            logger.debug("applyDesiredDevices: input → \(deviceID)")
            applyDevice(deviceID, on: au, label: "input")
        }
        if let deviceID = desiredOutputDeviceID, let au = engine.outputNode.audioUnit {
            logger.debug("applyDesiredDevices: output → \(deviceID)")
            applyDevice(deviceID, on: au, label: "output")
        }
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

    /// Reconnects the full chain: inputMixer → plugins (in order) → outputMixer → mainMixer.
    @MainActor
    private func rebuildChain() {
        // Disconnect everything downstream
        engine.disconnectNodeOutput(outputMixer)
        engine.disconnectNodeOutput(inputMixer)
        for node in pluginNodes.values {
            engine.disconnectNodeOutput(node)
        }

        // Build the ordered node sequence
        let nodes: [AVAudioNode] = pluginOrder.compactMap { pluginNodes[$0] }

        if nodes.isEmpty {
            engine.connect(inputMixer, to: outputMixer, format: nil)
        } else {
            engine.connect(inputMixer, to: nodes[0], format: nil)
            for i in 0..<(nodes.count - 1) {
                engine.connect(nodes[i], to: nodes[i + 1], format: nil)
            }
            engine.connect(nodes[nodes.count - 1], to: outputMixer, format: nil)
        }

        engine.connect(outputMixer, to: engine.mainMixerNode, format: nil)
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

    @MainActor
    func setOutputDevice(_ device: AudioDevice) throws {
        logger.debug("setOutputDevice: \(device.name) (id=\(device.id))")
        desiredOutputDeviceID = device.id
        restartIfRunning()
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

    // Count of tap callbacks — used to throttle diagnostic logging
    private var tapCallbackCount = 0

    private func startMetering() {
        tapCallbackCount = 0
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            let level = buffer.rmsLevel(channel: 0)
            self.inputLevel = level
            // Log first 5 callbacks so we can confirm tap is firing and check buffer content
            let count = self.tapCallbackCount
            if count < 5 {
                self.tapCallbackCount += 1
                logger.debug("inputTap[\(count)]: frameLength=\(buffer.frameLength) channels=\(buffer.format.channelCount) rms=\(level)")
            }
        }
        outputMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.outputLevel = buffer.rmsLevel(channel: 0)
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
