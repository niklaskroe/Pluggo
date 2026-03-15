import AVFoundation
import Foundation

/// Generates a click track using AVAudioEngine with synthesized tones.
/// Runs its own AVAudioEngine instance independently of the main audio graph.
///
/// Beat 1 of each bar gets an accented pitch; remaining beats get a lower pitch.
/// When timeSignature is .none, all beats are uniform (no accent).
final class Metronome: @unchecked Sendable {

    // MARK: - Published beat phase (used to drive UI animation)
    /// Fires on the main thread each time a beat occurs.
    /// Value is the beat index within the bar (0-based); 0 = downbeat.
    var onBeat: ((Int) -> Void)?

    /// Output volume, 0.0–1.0
    var volume: Float = 0.8 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    // MARK: - Private state
    private let engine     = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "dev.pluggo.metronome", qos: .userInteractive)

    private var currentBeat = 0
    private var totalBeats  = 4

    init() {
        engine.attach(playerNode)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
        try? engine.start()
    }

    // MARK: - Control

    func start(bpm: Double, timeSignature: AppState.TimeSignature, sound: AppState.ClickSound) {
        stop()
        currentBeat = 0
        totalBeats  = timeSignature.beats

        let interval = 60.0 / max(bpm, 1)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick(sound: sound, timeSignature: timeSignature) }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        playerNode.stop()
        currentBeat = 0
    }

    func updateBPM(_ bpm: Double) {
        // Timer doesn't support updating interval; caller restarts via start().
        // AppState.bpm didSet calls metronome.updateBPM which is a no-op here —
        // we instead rely on AppState restarting when needed.
    }

    // MARK: - Tick

    private func tick(sound: AppState.ClickSound, timeSignature: AppState.TimeSignature) {
        let beat = currentBeat
        let isAccent = (timeSignature != .none) && (beat == 0)

        let buffer = synthesize(sound: sound, accent: isAccent)
        playerNode.scheduleBuffer(buffer, completionHandler: nil)
        if !playerNode.isPlaying { playerNode.play() }

        let next = (beat + 1) % max(totalBeats, 1)
        currentBeat = next

        DispatchQueue.main.async { [weak self] in
            self?.onBeat?(beat)
        }
    }

    // MARK: - Synthesis

    private func synthesize(sound: AppState.ClickSound, accent: Bool) -> AVAudioPCMBuffer {
        let sampleRate: Double = 44100
        let duration: Double   = 0.06   // 60 ms click

        switch sound {
        case .beep:   return beep(sampleRate: sampleRate, duration: duration, accent: accent)
        case .wood:   return wood(sampleRate: sampleRate, duration: duration, accent: accent)
        case .stick:  return stick(sampleRate: sampleRate, duration: duration, accent: accent)
        case .hihat:  return hihat(sampleRate: sampleRate, duration: duration, accent: accent)
        }
    }

    // Sine tone with quick exponential decay
    private func beep(sampleRate: Double, duration: Double, accent: Bool) -> AVAudioPCMBuffer {
        let freq: Double = accent ? 1760 : 880   // A6 / A5
        return tone(sampleRate: sampleRate, duration: duration, freq: freq,
                    amplitude: accent ? 0.9 : 0.6, decayRate: 30)
    }

    // Low-frequency thump with fast decay — wood block feel
    private func wood(sampleRate: Double, duration: Double, accent: Bool) -> AVAudioPCMBuffer {
        let freq: Double = accent ? 900 : 600
        return tone(sampleRate: sampleRate, duration: duration * 0.8, freq: freq,
                    amplitude: accent ? 0.85 : 0.6, decayRate: 50)
    }

    // Short sharp click — filtered white noise burst
    private func stick(sampleRate: Double, duration: Double, accent: Bool) -> AVAudioPCMBuffer {
        let frameCount = AVAudioFrameCount(sampleRate * duration * 0.5)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let data = buffer.floatChannelData![0]
        let amp: Float = accent ? 0.9 : 0.6
        for i in 0..<Int(frameCount) {
            let env = Float(exp(-Double(i) / (sampleRate * 0.012)))
            let noise = Float.random(in: -1...1)
            data[i] = noise * env * amp
        }
        return buffer
    }

    // Bright noise burst with medium decay — hi-hat feel
    private func hihat(sampleRate: Double, duration: Double, accent: Bool) -> AVAudioPCMBuffer {
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let data = buffer.floatChannelData![0]
        let amp: Float = accent ? 0.7 : 0.45
        for i in 0..<Int(frameCount) {
            let env = Float(exp(-Double(i) / (sampleRate * 0.025)))
            // High-pass feel: alternate sign to emphasise high frequencies
            let noise = Float.random(in: -1...1)
            data[i] = noise * env * amp
        }
        return buffer
    }

    // MARK: - Helpers

    private func tone(sampleRate: Double, duration: Double, freq: Double,
                      amplitude: Double, decayRate: Double) -> AVAudioPCMBuffer {
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let envelope = exp(-decayRate * t)
            data[i] = Float(amplitude * envelope * sin(2 * .pi * freq * t))
        }
        return buffer
    }
}
