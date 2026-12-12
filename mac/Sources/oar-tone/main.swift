import AVFoundation
import CoreAudio
import Foundation
import OARAudio

// oar-tone [seconds=10] [amplitude=0.1] [device name substring="BlackHole 2ch"]
// A test sound source that plays a 440 Hz sine to a virtual device so tests are
// silent in the room. It refuses to play if the device isn't there (never falls
// back to the speakers).
let a = CommandLine.arguments
let seconds = a.count > 1 ? Double(a[1]) ?? 10 : 10
let amp = Float(a.count > 2 ? Double(a[2]) ?? 0.1 : 0.1)
let want = a.count > 3 ? a[3] : "BlackHole 2ch"

// Exactly one virtual device with that exact name; a Multi-Output device that includes
// BlackHole (and the speakers) must never be picked.
let matches = DeviceMonitor.scan(includeOurs: false).filter { $0.name == want && $0.transport == "virtual" }
guard matches.count == 1, let dev = matches.first else {
    FileHandle.standardError.write(Data("oar-tone: need exactly one virtual output device named \"\(want)\" (found \(matches.count)); not playing\n".utf8))
    exit(2)
}
let engine = AVAudioEngine()
do { try engine.outputNode.auAudioUnit.setDeviceID(dev.id) } catch {
    FileHandle.standardError.write(Data("oar-tone: can't select \(dev.name): \(error)\n".utf8)); exit(1)
}
let format = engine.outputNode.outputFormat(forBus: 0)
let rate = format.sampleRate
var phase = 0.0
let step = 2 * Double.pi * 440 / rate
let source = AVAudioSourceNode { _, _, frames, abl -> OSStatus in
    let bufs = UnsafeMutableAudioBufferListPointer(abl)
    for f in 0..<Int(frames) {
        let v = amp * Float(sin(phase))
        phase += step
        if phase > 2 * Double.pi { phase -= 2 * Double.pi }
        for b in bufs { b.mData!.assumingMemoryBound(to: Float.self)[f] = v }
    }
    return noErr
}
engine.attach(source)
engine.connect(source, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
do { try engine.start() } catch { FileHandle.standardError.write(Data("oar-tone: \(error)\n".utf8)); exit(1) }
print("oar-tone: playing to \(dev.name) for \(seconds) s")
fflush(stdout)
Thread.sleep(forTimeInterval: seconds)
engine.stop()
