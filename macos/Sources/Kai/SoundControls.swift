import AudioToolbox
import CoreAudio
import SwiftUI

@MainActor @Observable
private final class SoundSettings {
    enum Direction {
        case output, input

        var scope: AudioObjectPropertyScope {
            self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
        }

        var defaultDeviceProperty: AudioObjectPropertySelector {
            self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        }

        var minimumVolume: Double { self == .input ? 0.01 : 0 }

        func sliderValue(_ volume: Double) -> Double {
            min(max(volume, minimumVolume), 1)
        }
    }

    struct Device: Identifiable, Equatable {
        let id: AudioDeviceID
        let name: String
    }

    struct Sound: Equatable {
        var devices: [Device] = []
        var selected: AudioDeviceID = kAudioObjectUnknown
        var volume: Double?
        var muted: Bool?
    }

    private(set) var output = Sound()
    private(set) var input = Sound()
    private(set) var error: String?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    func refresh() {
        let devices = deviceIDs()
        let newOutput = snapshot(.output, devices: devices)
        let newInput = snapshot(.input, devices: devices)
        if output != newOutput { output = newOutput }
        if input != newInput { input = newInput }
    }

    func select(_ id: AudioDeviceID, direction: Direction) {
        guard id != kAudioObjectUnknown else { return }
        commit(write(system, address(direction.defaultDeviceProperty), value: id), error: "Couldn’t switch audio devices.")
    }

    func changeVolume(_ volume: Double, direction: Direction) {
        let device = direction == .output ? output.selected : input.selected
        let addresses = volumeProperties(device, direction: direction)
        guard !addresses.isEmpty else { return }
        let levels = addresses.map { read(device, $0, initial: Float32(0)) ?? 0 }
        let maximum = levels.max() ?? 0
        let target = Float32(direction.sliderValue(volume))
        let updates = zip(addresses, levels).map { property, level in
            let scaled = maximum > 0 ? target * (level / maximum) : target
            return write(device, property, value: scaled)
        }
        commit(updates.allSatisfy { $0 }, error: "Couldn’t change the device’s volume.")
    }

    func toggleMute(_ direction: Direction) {
        let current = direction == .output ? output : input
        guard let muted = current.muted else { return }
        let properties = controlProperties(current.selected, direction: direction, selector: kAudioDevicePropertyMute)
        guard !properties.isEmpty else { return }
        let updates = properties.map { write(current.selected, $0, value: UInt32(muted ? 0 : 1)) }
        commit(updates.allSatisfy { $0 }, error: "Couldn’t change the device’s mute setting.")
    }

    private func commit(_ success: Bool, error message: String) {
        error = success ? nil : message
        refresh()
    }

    private func snapshot(_ direction: Direction, devices: [AudioDeviceID]) -> Sound {
        let selected = read(system, address(direction.defaultDeviceProperty), initial: AudioDeviceID(0)) ?? kAudioObjectUnknown
        let choices = devices.compactMap { id -> Device? in
            guard id == selected || channelCount(id, direction: direction) > 0 else { return nil }
            guard let reference = read(id, address(kAudioObjectPropertyName), initial: nil as Unmanaged<CFString>?),
                  let name = reference?.takeRetainedValue() else {
                return nil
            }
            return Device(id: id, name: name as String)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard selected != kAudioObjectUnknown else { return Sound(devices: choices) }
        let levels = volumeProperties(selected, direction: direction).compactMap {
            read(selected, $0, initial: Float32(0))
        }
        let mutes = controlProperties(selected, direction: direction, selector: kAudioDevicePropertyMute).compactMap {
            read(selected, $0, initial: UInt32(0))
        }
        return Sound(devices: choices, selected: selected, volume: levels.max().map(Double.init),
                     muted: mutes.isEmpty ? nil : mutes.allSatisfy { $0 != 0 })
    }

    private func deviceIDs() -> [AudioDeviceID] {
        var property = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        let stride = MemoryLayout<AudioDeviceID>.stride
        guard Int(size) >= stride, Int(size) % stride == 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / stride)
        let status = devices.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(devices.prefix(Int(size) / stride)) : []
    }

    private func channelCount(_ device: AudioDeviceID, direction: Direction) -> UInt32 {
        var property = address(kAudioDevicePropertyStreamConfiguration, scope: direction.scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, buffer) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(buffer.bindMemory(to: AudioBufferList.self, capacity: 1))
        return list.reduce(0) { $0 + $1.mNumberChannels }
    }

    private func volumeProperties(_ device: AudioDeviceID, direction: Direction) -> [AudioObjectPropertyAddress] {
        let virtual = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope)
        if isSettable(device, virtual), read(device, virtual, initial: Float32(0)) != nil { return [virtual] }
        return controlProperties(device, direction: direction, selector: kAudioDevicePropertyVolumeScalar)
    }

    private func controlProperties(_ device: AudioDeviceID, direction: Direction,
                                   selector: AudioObjectPropertySelector) -> [AudioObjectPropertyAddress] {
        let main = address(selector, scope: direction.scope)
        if isSettable(device, main) { return [main] }
        let count = channelCount(device, direction: direction)
        guard count > 0 else { return [] }
        return (1...count).map { address(selector, scope: direction.scope, element: $0) }
            .filter { isSettable(device, $0) }
    }

    private func address(_ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                         element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func isSettable(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var property = address
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &property)
            && AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
    }

    private func read<Value>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: Value) -> Value? {
        var property = address
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    private func write<Value>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, value: Value) -> Bool {
        var property = address
        return withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(id, &property, 0, nil, UInt32($0.count), $0.baseAddress!) == noErr
        }
    }
}

struct QuickSoundControls: View {
    @State private var sound = SoundSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sound")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            controls("Output", direction: .output)
            controls("Input", direction: .input)
            if let error = sound.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .controlSize(.small)
        .task {
            while !Task.isCancelled {
                sound.refresh()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func controls(_ label: String, direction: SoundSettings.Direction) -> some View {
        let current = direction == .output ? sound.output : sound.input
        return VStack(spacing: 7) {
            HStack {
                Text(label).font(.callout.weight(.semibold))
                Spacer()
                Picker(label, selection: Binding(
                    get: { direction == .output ? sound.output.selected : sound.input.selected },
                    set: { sound.select($0, direction: direction) }
                )) {
                    if !current.devices.contains(where: { $0.id == current.selected }) {
                        Text("No device selected").tag(current.selected)
                    }
                    ForEach(current.devices) { device in Text(device.name).tag(device.id) }
                }
                .labelsHidden()
                .frame(maxWidth: 248)
                .disabled(current.devices.isEmpty)
            }
            HStack(spacing: 9) {
                if let muted = current.muted {
                    Button {
                        sound.toggleMute(direction)
                    } label: {
                        Image(systemName: direction == .input
                              ? (muted ? "mic.slash.fill" : "mic.fill")
                              : (muted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                            .frame(width: 20)
                    }
                    .buttonStyle(.plain)
                    .help(muted ? "Unmute \(label.lowercased())" : "Mute \(label.lowercased())")
                    .accessibilityLabel(muted ? "Unmute \(label.lowercased())" : "Mute \(label.lowercased())")
                }
                if let volume = current.volume {
                    Slider(value: Binding(
                        get: {
                            let level = direction == .output ? sound.output.volume : sound.input.volume
                            return direction.sliderValue(level ?? direction.minimumVolume)
                        },
                        set: { sound.changeVolume($0, direction: direction) }
                    ), in: direction.minimumVolume...1) {
                        Text(direction == .output ? "Output volume" : "Input gain")
                    }
                    .labelsHidden()
                    Text(direction.sliderValue(volume).formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 38, alignment: .trailing)
                } else {
                    Text(current.devices.isEmpty ? "No \(label.lowercased()) devices" : "Level is controlled by the device")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

}
