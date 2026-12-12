import CoreAudio
import Foundation

/// Thin helpers over AudioObjectGetPropertyData.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func get<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, default value: T) -> T {
        var addr = address(selector, scope)
        var v = value
        var size = UInt32(MemoryLayout<T>.size)
        let err = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v)
        return err == noErr ? v : value
    }

    static func array<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, of: T.Type) -> [T] {
        var addr = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let buf = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { buf.deallocate() }
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, buf) == noErr else { return [] }
        let typed = buf.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: Int(size) / MemoryLayout<T>.stride))
    }

    static func string(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        let err = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
        guard err == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    @discardableResult
    static func set<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) -> OSStatus {
        var addr = address(selector)
        var v = value
        return AudioObjectSetPropertyData(obj, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static func deviceID(forUID uid: String) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafeMutablePointer(to: &cf) { q in
            AudioObjectGetPropertyData(system, &addr, UInt32(MemoryLayout<CFString>.size), q, &size, &id)
        }
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// Registers a block listener on the main queue; returns a token that removes it.
    static func listen(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ block: @escaping () -> Void) -> () -> Void {
        var addr = address(selector)
        let listener: AudioObjectPropertyListenerBlock = { _, _ in block() }
        AudioObjectAddPropertyListenerBlock(obj, &addr, DispatchQueue.main, listener)
        return { var a = addr; AudioObjectRemovePropertyListenerBlock(obj, &a, DispatchQueue.main, listener) }
    }
}
