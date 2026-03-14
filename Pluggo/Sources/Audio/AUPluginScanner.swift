import AVFoundation
import CoreAudioKit

/// Lightweight description of an installed Audio Unit component.
struct AUPluginDescription: Identifiable, Hashable {
    let id: UUID
    let name: String
    let manufacturer: String
    let typeName: String          // e.g. "Effect", "Instrument", "MIDI Effect"
    let componentDescription: AudioComponentDescription

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// Scans the system for installed Audio Unit components using AVAudioUnitComponentManager.
@MainActor
final class AUPluginScanner: ObservableObject {
    @Published private(set) var plugins: [AUPluginDescription] = []
    @Published private(set) var isScanning = false

    // AU type codes we care about for a guitar rig host
    nonisolated private static let supportedTypes: [OSType] = [
        kAudioUnitType_Effect,
        kAudioUnitType_MusicEffect,
        kAudioUnitType_MusicDevice,
        kAudioUnitType_MIDIProcessor,
    ]

    func scan() {
        guard !isScanning else { return }
        isScanning = true

        Task.detached(priority: .userInitiated) {
            var results: [AUPluginDescription] = []
            let manager = AVAudioUnitComponentManager.shared()

            for type in AUPluginScanner.supportedTypes {
                var desc = AudioComponentDescription(
                    componentType: type,
                    componentSubType: 0,
                    componentManufacturer: 0,
                    componentFlags: 0,
                    componentFlagsMask: 0
                )
                let components = manager.components(matching: desc)
                for component in components {
                    let plugin = AUPluginDescription(
                        id: UUID(),
                        name: component.name,
                        manufacturer: component.manufacturerName,
                        typeName: Self.typeName(for: type),
                        componentDescription: component.audioComponentDescription
                    )
                    results.append(plugin)
                }
                _ = desc // suppress unused warning
            }

            // Sort: effects first, then by manufacturer + name
            results.sort {
                if $0.typeName != $1.typeName { return $0.typeName < $1.typeName }
                if $0.manufacturer != $1.manufacturer { return $0.manufacturer < $1.manufacturer }
                return $0.name < $1.name
            }

            await MainActor.run {
                self.plugins = results
                self.isScanning = false
            }
        }
    }

    nonisolated private static func typeName(for type: OSType) -> String {
        switch type {
        case kAudioUnitType_Effect:       return "Effect"
        case kAudioUnitType_MusicEffect:  return "Music Effect"
        case kAudioUnitType_MusicDevice:  return "Instrument"
        case kAudioUnitType_MIDIProcessor: return "MIDI Effect"
        default:                          return "Other"
        }
    }
}
