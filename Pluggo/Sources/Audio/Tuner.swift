import AVFoundation
import Foundation

/// Detects pitch from an audio buffer stream using the YIN algorithm.
///
/// Usage:
///   1. Call `start(inputMixer:sampleRate:)` to install a tap.
///   2. Observe `onPitchUpdate` on the main thread.
///   3. Call `stop()` to remove the tap.
///
/// YIN reference: de Cheveigné & Kawahara (2002).
final class Tuner: @unchecked Sendable {

    // MARK: - Output

    struct Pitch {
        let frequency: Double   // Hz, 0 if no pitch detected
        let note: String        // e.g. "A", "C#"
        let octave: Int         // e.g. 4
        let cents: Double       // deviation from nearest note, -50…+50
        let isClear: Bool       // true if confidence is high enough to display
    }

    /// Called on the main thread whenever a new pitch estimate is available.
    var onPitchUpdate: ((Pitch) -> Void)?

    // MARK: - Private

    private var tappedNode: AVAudioMixerNode?
    private let yinThreshold: Double = 0.10   // lower = stricter; 0.10 is a good default
    private let minFreq: Double = 60.0         // E2 — lowest guitar note
    private let maxFreq: Double = 1400.0       // well above highest fret

    // MARK: - Control

    func start(inputMixer: AVAudioMixerNode, sampleRate: Double) {
        stop()
        tappedNode = inputMixer
        let bufSize: AVAudioFrameCount = 4096
        inputMixer.installTap(onBus: 0, bufferSize: bufSize, format: nil) { [weak self] buffer, _ in
            self?.process(buffer: buffer, sampleRate: sampleRate)
        }
    }

    func stop() {
        tappedNode?.removeTap(onBus: 0)
        tappedNode = nil
    }

    // MARK: - YIN

    private func process(buffer: AVAudioPCMBuffer, sampleRate: Double) {
        guard let data = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        // Use channel 0 (mono input)
        let samples = Array(UnsafeBufferPointer(start: data[0], count: frameCount))

        // Quick RMS gate — skip silent buffers
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(frameCount))
        guard rms > 0.01 else {
            let silent = Pitch(frequency: 0, note: "-", octave: 0, cents: 0, isClear: false)
            DispatchQueue.main.async { [weak self] in self?.onPitchUpdate?(silent) }
            return
        }

        // YIN difference function
        let halfLen = frameCount / 2
        var d = [Double](repeating: 0, count: halfLen)
        for tau in 1..<halfLen {
            var sum = 0.0
            for i in 0..<halfLen {
                let delta = Double(samples[i]) - Double(samples[i + tau])
                sum += delta * delta
            }
            d[tau] = sum
        }

        // Cumulative mean normalised difference
        var cmndf = [Double](repeating: 0, count: halfLen)
        cmndf[0] = 1.0
        var runSum = 0.0
        for tau in 1..<halfLen {
            runSum += d[tau]
            cmndf[tau] = runSum > 0 ? d[tau] * Double(tau) / runSum : 1.0
        }

        // Find first minimum below threshold
        let minTau = Int(sampleRate / maxFreq)
        let maxTau = Int(sampleRate / minFreq)

        var foundTau: Int? = nil
        for tau in minTau..<min(maxTau, halfLen - 1) {
            if cmndf[tau] < yinThreshold && cmndf[tau] < cmndf[tau + 1] {
                foundTau = tau
                break
            }
        }

        guard let tau = foundTau else {
            let unclear = Pitch(frequency: 0, note: "-", octave: 0, cents: 0, isClear: false)
            DispatchQueue.main.async { [weak self] in self?.onPitchUpdate?(unclear) }
            return
        }

        // Parabolic interpolation for sub-sample accuracy
        let refinedTau: Double
        if tau > 0 && tau < halfLen - 1 {
            let s0 = cmndf[tau - 1], s1 = cmndf[tau], s2 = cmndf[tau + 1]
            let denom = s0 - 2 * s1 + s2
            refinedTau = denom != 0 ? Double(tau) - (s2 - s0) / (2 * denom) : Double(tau)
        } else {
            refinedTau = Double(tau)
        }

        let frequency = sampleRate / refinedTau
        let pitch = pitchInfo(frequency: frequency, isClear: true)
        DispatchQueue.main.async { [weak self] in self?.onPitchUpdate?(pitch) }
    }

    // MARK: - Note calculation

    private func pitchInfo(frequency: Double, isClear: Bool) -> Pitch {
        guard frequency > 0 else {
            return Pitch(frequency: 0, note: "-", octave: 0, cents: 0, isClear: false)
        }
        // MIDI note number (A4 = 69 = 440 Hz)
        let midiNote = 12 * log2(frequency / 440.0) + 69
        let nearestMidi = midiNote.rounded()
        let cents = (midiNote - nearestMidi) * 100

        let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let noteIndex = Int(nearestMidi) % 12
        let octave    = Int(nearestMidi) / 12 - 1

        let note = noteIndex >= 0 && noteIndex < 12 ? noteNames[noteIndex] : "-"
        return Pitch(frequency: frequency, note: note, octave: octave, cents: cents, isClear: isClear)
    }
}
