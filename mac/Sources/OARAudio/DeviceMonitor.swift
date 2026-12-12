import CoreAudio
import Foundation

public struct AudioDevice: Codable, Equatable, Sendable {
    public var id: UInt32
    public var uid: String
    public var name: String
    public var transport: String
    public var isDefault: Bool
}

/// Our own private aggregate devices (stage 16) carry this UID prefix.
public let aggregateUIDPrefix = "com.openaudiorouter.aggregate."

/// Lists output devices and calls `onChange` (main queue) when the list or the default changes.
public final class DeviceMonitor {
    public private(set) var devices: [AudioDevice] = []
    public var onChange: (() -> Void)?
    var tokens: [() -> Void] = []

    public init(listen: Bool = true) {
        devices = Self.scan(includeOurs: false)
        guard listen else { return }
        for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            tokens.append(CA.listen(CA.system, sel) { [weak self] in self?.refresh() })
        }
    }

    deinit { tokens.forEach { $0() } }

    public func refresh() {
        let next = Self.scan(includeOurs: false)
        guard next != devices else { return }
        devices = next
        onChange?()
    }

    /// "" is the current system default output.
    public func device(uid: String) -> AudioDevice? { uid.isEmpty ? defaultDevice : devices.first { $0.uid == uid } }
    public var defaultDevice: AudioDevice? { devices.first { $0.isDefault } }

    public func setDefaultOutput(uid: String) throws {
        guard let id = CA.deviceID(forUID: uid) else { throw AudioError("no device with UID \(uid)") }
        let err = CA.set(CA.system, kAudioHardwarePropertyDefaultOutputDevice, id)
        guard err == noErr else { throw AudioError("set default output failed (\(err))") }
    }

    /// Every device with output streams. `includeOurs` also returns our private aggregates.
    public static func scan(includeOurs: Bool) -> [AudioDevice] {
        let def: AudioObjectID = CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, default: 0)
        return CA.array(CA.system, kAudioHardwarePropertyDevices, of: AudioObjectID.self).compactMap { id in
            let streams = CA.array(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput, of: AudioObjectID.self)
            guard !streams.isEmpty, let uid = CA.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            if !includeOurs && uid.hasPrefix(aggregateUIDPrefix) { return nil }
            let name = CA.string(id, kAudioObjectPropertyName) ?? uid
            let t: UInt32 = CA.get(id, kAudioDevicePropertyTransportType, default: 0)
            return AudioDevice(id: id, uid: uid, name: name, transport: transportName(t), isDefault: id == def)
        }
    }

    static func transportName(_ t: UInt32) -> String {
        switch t {
        case kAudioDeviceTransportTypeBuiltIn: return "built-in"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "bluetooth"
        case kAudioDeviceTransportTypeUSB: return "usb"
        case kAudioDeviceTransportTypeVirtual: return "virtual"
        case kAudioDeviceTransportTypeHDMI: return "hdmi"
        case kAudioDeviceTransportTypeDisplayPort: return "displayport"
        case kAudioDeviceTransportTypeAirPlay: return "airplay"
        case kAudioDeviceTransportTypeAggregate: return "aggregate"
        case kAudioDeviceTransportTypeThunderbolt: return "thunderbolt"
        case kAudioDeviceTransportTypePCI: return "pci"
        case kAudioDeviceTransportTypeFireWire: return "firewire"
        case kAudioDeviceTransportTypeAVB: return "avb"
        default: return "unknown"
        }
    }
}

public struct AudioError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}
