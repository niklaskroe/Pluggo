import CoreAudio
import Foundation

/// Represents a CoreAudio device (input or output).
struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let hasInput: Bool
    let hasOutput: Bool
}

/// Enumerates and observes CoreAudio devices on the system.
@MainActor
final class AudioDeviceManager: ObservableObject {
    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var defaultInputDevice: AudioDevice?
    @Published private(set) var defaultOutputDevice: AudioDevice?

    init() {
        refresh()
        listenForDeviceChanges()
    }

    // MARK: - Public

    func refresh() {
        devices = fetchAllDevices()
        defaultInputDevice = fetchDefaultDevice(scope: kAudioHardwarePropertyDefaultInputDevice)
        defaultOutputDevice = fetchDefaultDevice(scope: kAudioHardwarePropertyDefaultOutputDevice)
    }

    var inputDevices: [AudioDevice] { devices.filter(\.hasInput) }
    var outputDevices: [AudioDevice] { devices.filter(\.hasOutput) }

    // MARK: - CoreAudio queries

    private func fetchAllDevices() -> [AudioDevice] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize) == noErr else {
            return []
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        return deviceIDs.compactMap { makeDevice(id: $0) }
    }

    private func fetchDefaultDevice(scope: AudioObjectPropertySelector) -> AudioDevice? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: scope,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = kAudioDeviceUnknown
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceID) == noErr else {
            return nil
        }
        return makeDevice(id: deviceID)
    }

    private func makeDevice(id: AudioDeviceID) -> AudioDevice? {
        guard let name = deviceName(id: id) else { return nil }
        return AudioDevice(
            id: id,
            name: name,
            hasInput: channelCount(id: id, scope: kAudioDevicePropertyScopeInput) > 0,
            hasOutput: channelCount(id: id, scope: kAudioDevicePropertyScopeOutput) > 0
        )
    }

    private func deviceName(id: AudioDeviceID) -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &name) == noErr,
              let name else { return nil }
        return name.takeRetainedValue() as String
    }

    private func channelCount(id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &propertyAddress, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return 0
        }
        let bufferList = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: Int(dataSize))
        defer { bufferList.deallocate() }
        guard AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, bufferList) == noErr else {
            return 0
        }
        let ablPtr = UnsafeMutableAudioBufferListPointer(bufferList)
        return ablPtr.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    // MARK: - Device change notifications

    private func listenForDeviceChanges() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            DispatchQueue.main
        ) { [weak self] _, _ in
            self?.refresh()
        }
    }
}
