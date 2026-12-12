import CoreAudio
import Foundation
import OARCore

/// Routes one app's audio to one output device:
/// process tap (original muted) → private aggregate device on the target → IOProc
/// that copies the tap's input to the device's output with gain and a meter.
public final class AppRouter {
    public let bundleID: String
    public private(set) var processObjectIDs: [AudioObjectID]
    public private(set) var deviceUID: String
    public private(set) var percent: Int

    var tapID = AudioObjectID(kAudioObjectUnknown)
    var aggregateID = AudioObjectID(kAudioObjectUnknown)
    var procID: AudioDeviceIOProcID?

    /// Shared with the real-time IOProc: [gain, rms, peak]. Aligned 32-bit floats; the
    /// IOProc only does plain loads/stores here (no locks, no allocation).
    // ponytail: plain aligned Float loads/stores between threads (atomic on arm64/x86, not formally in Swift); use Synchronization.Atomic once macOS 15 is the floor
    let shared: UnsafeMutablePointer<Float>

    public init(bundleID: String, processObjectIDs: [AudioObjectID], deviceUID: String, percent: Int) throws {
        self.bundleID = bundleID
        self.processObjectIDs = processObjectIDs
        self.deviceUID = deviceUID
        self.percent = Volume.clamp(Double(percent))
        shared = .allocate(capacity: 6)
        shared.initialize(repeating: 0, count: 6)
        shared[0] = Volume.gain(self.percent)
        do { try build() } catch { teardown(); shared.deallocate(); throw error }
    }

    deinit {
        teardown()
        shared.deallocate()
    }

    public var level: (rms: Float, peak: Float) { (shared[1], shared[2]) }
    /// IO cycles run, input channels and input frames seen in the last cycle (diagnostics).
    public var debug: [String: Double] { ["cycles": Double(shared[3]), "inChannels": Double(shared[4]), "inFrames": Double(shared[5])] }

    public func setGain(_ percent: Int) {
        self.percent = Volume.clamp(Double(percent))
        shared[0] = Volume.gain(self.percent)
    }

    public func setDevice(_ uid: String) throws {
        guard uid != deviceUID else { return }
        teardown()
        deviceUID = uid
        try build()
    }

    /// New helper processes (or ones that went away) need a new tap; there's a brief gap.
    public func setProcesses(_ ids: [AudioObjectID]) throws {
        guard Set(ids) != Set(processObjectIDs) else { return }
        teardown()
        processObjectIDs = ids
        try build()
    }

    public func stop() { teardown() }

    func build() throws {
        guard CA.deviceID(forUID: deviceUID) != nil else { throw AudioError("output device \(deviceUID) not found") }
        let desc = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        desc.uuid = UUID()
        desc.name = "Open Audio Router: \(bundleID)"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        var err = AudioHardwareCreateProcessTap(desc, &tapID)
        guard err == noErr else { tapID = AudioObjectID(kAudioObjectUnknown); throw AudioError("create tap failed (\(err))") }

        let aggUID = aggregateUIDPrefix + UUID().uuidString
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Open Audio Router (\(bundleID))",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        err = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggregateID)
        guard err == noErr else { aggregateID = AudioObjectID(kAudioObjectUnknown); throw AudioError("create aggregate failed (\(err))") }

        // The aggregate's input buffers are the target device's own input streams (BlackHole has
        // some: the loopback of its output) followed by the tap. Reading the wrong one feeds our
        // output back into itself, so skip the device's inputs.
        let devID = CA.deviceID(forUID: deviceUID)!
        let tapIndex = CA.array(devID, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput, of: AudioObjectID.self).count
        let shared = self.shared
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, _, output, _ in
            AppRouter.render(input, output, shared, tapIndex: tapIndex)
        }
        guard err == noErr else { procID = nil; throw AudioError("create IOProc failed (\(err))") }
        err = AudioDeviceStart(aggregateID, procID)
        guard err == noErr else { throw AudioError("start failed (\(err))") }
    }

    func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let p = procID {
                AudioDeviceStop(aggregateID, p)
                AudioDeviceDestroyIOProcID(aggregateID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        shared[1] = 0
        shared[2] = 0
    }

    /// Real-time: no allocation, no locks, no Swift arrays.
    @inline(__always)
    static func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>,
                       _ shared: UnsafeMutablePointer<Float>, tapIndex: Int) {
        let gain = shared[0]
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        var inData: UnsafePointer<Float>?
        var inCh = 0, inFrames = 0
        if tapIndex < ins.count, let d = ins[tapIndex].mData, ins[tapIndex].mNumberChannels > 0 {
            inData = UnsafePointer(d.assumingMemoryBound(to: Float.self))
            inCh = Int(ins[tapIndex].mNumberChannels)
            inFrames = Int(ins[tapIndex].mDataByteSize) / (4 * inCh)
        }
        var sum: Float = 0, peak: Float = 0, n = 0
        for b in 0..<outs.count {
            guard let od = outs[b].mData else { continue }
            let out = od.assumingMemoryBound(to: Float.self)
            let ch = max(1, Int(outs[b].mNumberChannels))
            let frames = Int(outs[b].mDataByteSize) / (4 * ch)
            for f in 0..<frames {
                for c in 0..<ch {
                    var v: Float = 0
                    if let src = inData, f < inFrames { v = Volume.softClip(src[f * inCh + (c % inCh)] * gain) }
                    out[f * ch + c] = v
                    if b == 0 { sum += v * v; peak = max(peak, abs(v)); n += 1 }
                }
            }
        }
        shared[3] += 1
        shared[4] = Float(inCh)
        shared[5] = Float(inFrames)
        shared[1] = n > 0 ? (sum / Float(n)).squareRoot() : 0
        shared[2] = peak
    }
}
