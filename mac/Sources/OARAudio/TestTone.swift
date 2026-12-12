import AVFoundation
import AudioToolbox

/// Settings → Devices "Test": a 0.8 s 660 Hz tone through one device, on its own
/// AVAudioEngine so it never touches the system default output.
public final class TestTone {
    private var engine: AVAudioEngine?

    public init() {}

    public func play(deviceID: AudioDeviceID, seconds: Double = 0.8, amplitude: Float = 0.2, frequency: Double = 660) throws {
        stop()
        let engine = AVAudioEngine()
        guard let unit = engine.outputNode.audioUnit else { throw NSError(domain: "TestTone", code: 1) }
        var dev = deviceID
        let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard st == noErr else { throw NSError(domain: "TestTone", code: Int(st), userInfo: [NSLocalizedDescriptionKey: "can't use that device (\(st))"]) }
        let format = engine.outputNode.inputFormat(forBus: 0)
        let rate = format.sampleRate > 0 ? format.sampleRate : 48000
        let total = Int(seconds * rate), fade = Int(0.02 * rate)
        var n = 0
        let source = AVAudioSourceNode { _, _, frames, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            for f in 0..<Int(frames) {
                let i = n + f
                let env = i >= total ? 0 : Float(min(1, Double(min(i, total - i)) / Double(fade)))
                let v = amplitude * env * Float(sin(2 * .pi * frequency * Double(i) / rate))
                for b in bufs { b.mData?.assumingMemoryBound(to: Float.self)[f] = v }
            }
            n += Int(frames)
            return noErr
        }
        let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: format.channelCount > 0 ? format.channelCount : 2)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: mono)
        try engine.start()
        self.engine = engine
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.1) { [weak self] in
            if self?.engine === engine { self?.stop() }
        }
    }

    public func stop() {
        engine?.stop()
        engine = nil
    }
}
