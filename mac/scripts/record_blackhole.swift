// swift mac/scripts/record_blackhole.swift [seconds=2]
// Records BlackHole 2ch's input (what apps send to BlackHole loops back there) and
// prints the RMS. Needs microphone permission for the app running it.
import Foundation
import CoreAudio

func uid(_ id: AudioObjectID) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<CFString?>.size)
    return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v?.takeRetainedValue() as String? : nil
}
var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var size: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
guard let bh = ids.first(where: { uid($0)?.hasPrefix("BlackHole2ch") == true }) else { print("NO BLACKHOLE"); exit(2) }

let seconds = CommandLine.arguments.count > 1 ? Double(CommandLine.arguments[1]) ?? 2 : 2
// A raw IOProc on BlackHole reads its input streams (Float32) directly.
var sum = 0.0, n = 0
let lock = NSLock()
var proc: AudioDeviceIOProcID?
let err = AudioDeviceCreateIOProcIDWithBlock(&proc, bh, nil) { _, input, _, _, _ in
    let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
    lock.lock(); defer { lock.unlock() }
    for b in bufs {
        guard let d = b.mData else { continue }
        let p = d.assumingMemoryBound(to: Float.self)
        for i in 0..<Int(b.mDataByteSize) / 4 { let v = Double(p[i]); sum += v * v; n += 1 }
    }
}
guard err == noErr, AudioDeviceStart(bh, proc) == noErr else { print("RECORD FAILED \(err)"); exit(1) }
Thread.sleep(forTimeInterval: seconds)
AudioDeviceStop(bh, proc)
AudioDeviceDestroyIOProcID(bh, proc!)
lock.lock()
print(String(format: "BLACKHOLE RMS %.4f (%d samples)", n > 0 ? (sum / Double(n)).squareRoot() : 0, n))
