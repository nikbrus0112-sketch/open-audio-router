import Foundation
import Testing
@testable import OARCore

func near(_ a: Double, _ b: Double, _ eps: Double) -> Bool { abs(a - b) <= eps }
func sine(_ amp: Float, _ n: Int = 4800) -> [Float] {
    (0..<n).map { amp * Float(sin(2 * Double.pi * 440 * Double($0) / 48000)) }
}

// Same cases as test/lib.test.js findDevice, plus Core Audio suffix cases.
@Test func matcherCasesFromExtension() {
    let names = ["MacBook Air Speakers", "AirPods Pro", "BlackHole 2ch (Virtual)"]
    #expect(DeviceNameMatcher.find("AirPods Pro", in: names) == 1)
    #expect(DeviceNameMatcher.find("  airpods   pro ", in: names) == 1)
    #expect(DeviceNameMatcher.find("Default - MacBook Air Speakers", in: names) == 0)
    #expect(DeviceNameMatcher.find("Sony WH-1000XM5", in: names) == nil)
    #expect(DeviceNameMatcher.find("", in: names) == nil)
    #expect(DeviceNameMatcher.normalize("Communications - Headset") == "headset")
}

@Test func matcherSuffixes() {
    let coreAudio = ["MacBook Air Speakers", "AirPods Pro", "BlackHole 2ch"]
    #expect(DeviceNameMatcher.find("MacBook Air Speakers (Built-in)", in: coreAudio) == 0)
    #expect(DeviceNameMatcher.find("Default - AirPods Pro (Bluetooth)", in: coreAudio) == 1)
    #expect(DeviceNameMatcher.find("BlackHole 2ch (Virtual)", in: coreAudio) == 2)
    #expect(DeviceNameMatcher.normalize("Studio (Mono)") == "studio (mono)") // unknown suffix kept
    // Chrome labels USB devices with "(vid:pid)".
    #expect(DeviceNameMatcher.find("Scarlett 2i2 USB (1235:8210)", in: ["Scarlett 2i2 USB"]) == 0)
}

// Meter parity with test/meter.test.js (same inputs, same outputs).
@Test func meterSilence() {
    #expect(Meter.rms([Float](repeating: 0, count: 1024)) == 0)
    #expect(Meter.rms([]) == 0)
    #expect(Meter.toDbfs(0) == -.infinity)
    #expect(Meter.toBar(Meter.toDbfs(0)) == 0)
}

@Test func meterSine() {
    let r = Meter.rms(sine(1))
    #expect(near(r, 0.5.squareRoot(), 0.002))
    #expect(near(Meter.toDbfs(r), -3.01, 0.03))
    #expect(near(Meter.toBar(Meter.toDbfs(r)), 0.95, 0.005))
    #expect(near(Meter.rms(sine(0.5)), 0.354, 0.002))
}

@Test func meterBar() {
    #expect(Meter.toBar(-60) == 0)
    #expect(Meter.toBar(-30) == 0.5)
    #expect(Meter.toBar(0) == 1)
    #expect(Meter.toBar(-120) == 0)
    #expect(Meter.toBar(6) == 1)
    #expect(Meter.toBar(.nan) == 0)
}

@Test func meterSmooth() {
    let up = Meter.smooth(0, 1, dtMs: 30)
    let down = 1 - Meter.smooth(1, 0, dtMs: 30)
    #expect(near(up, 1 - exp(-1), 1e-9))
    #expect(up > 0.6 && down < 0.1)
    #expect(near(Meter.smooth(1, 0, dtMs: 300), exp(-1), 1e-9))
    #expect(Meter.smooth(0.5, 0.5, dtMs: 50) == 0.5)
    #expect(Meter.smooth(0.2, 0.9, dtMs: 0) == 0.2)
}

@Test func meterPeak() {
    var p = Meter.peakHold(nil, 0.8, dtMs: 16)
    #expect(p == .init(value: 0.8, heldMs: 0))
    p = Meter.peakHold(p, 0.3, dtMs: 500); #expect(p.value == 0.8)
    p = Meter.peakHold(p, 0.3, dtMs: 500); #expect(p.value == 0.8)
    p = Meter.peakHold(p, 0.3, dtMs: 200); #expect(near(p.value, 0.6, 1e-6))
    p = Meter.peakHold(p, 0.3, dtMs: 2000); #expect(p.value == 0.3)
    p = Meter.peakHold(p, 0.9, dtMs: 16); #expect(p == .init(value: 0.9, heldMs: 0))
}

@Test func volume() {
    #expect(Volume.clamp(-10) == 0)
    #expect(Volume.clamp(350) == 300)
    #expect(Volume.clamp(.nan) == 100)
    #expect(Volume.clamp(149.6) == 150)
    #expect(Volume.gain(250) == 2.5)
    #expect(Volume.softClip(0.5) == 0.5)
    #expect(Volume.softClip(-0.8) == -0.8)
    #expect(Volume.softClip(3) <= 1 && Volume.softClip(3) > 0.99)
    #expect(Volume.softClip(1.0) < 1)
    #expect(Volume.softClip(-3) == -Volume.softClip(3))
    #expect(abs(Volume.softClip(0.8001) - 0.8001) < 1e-4) // smooth at the knee
}

@Test func ruleStoreRoundTripAndRecovery() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oar-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("rules.json")
    let s = RuleStore(url: url)
    #expect(s.rules.isEmpty)
    try s.set(AppRule(bundleID: "com.spotify.client", deviceUID: "uid-1", deviceName: "AirPods", percent: 999))
    try s.set(AppRule(bundleID: "afplay", deviceUID: "uid-2"))
    let back = RuleStore(url: url)
    #expect(back.rules.count == 2)
    #expect(back.rules["com.spotify.client"]?.percent == 300)
    try back.delete("afplay")
    #expect(RuleStore(url: url).rules.keys.sorted() == ["com.spotify.client"])

    try Data("{not json".utf8).write(to: url)
    let bad = RuleStore(url: url)
    #expect(bad.rules.isEmpty)
    let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("rules.json.corrupt-") }
    #expect(aside.count == 1)
    try bad.set(AppRule(bundleID: "x", deviceUID: "y"))
    #expect(RuleStore(url: url).rules.count == 1)
}

@Test func ruleStoreKeepsGoodEntriesAndClamps() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oar-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("rules.json")
    try Data(#"[{"bundleID":"a","deviceUID":"u"},1,null,"x",{"bundleID":"b"},{"bundleID":"c","deviceUID":"v","percent":999}]"#.utf8).write(to: url)
    let s = RuleStore(url: url)
    #expect(s.rules.keys.sorted() == ["a", "c"])
    #expect(s.rules["a"]?.percent == 100 && s.rules["a"]?.deviceName == "")
    #expect(s.rules["c"]?.percent == 300)
}

@Test func ruleStoreRefusesToOverwriteUnreadableFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oar-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("rules.json")
    try Data(#"[{"bundleID":"a","deviceUID":"u"}]"#.utf8).write(to: url)
    chmod(url.path, 0o000)
    defer { chmod(url.path, 0o600) }
    let s = RuleStore(url: url)
    #expect(s.readError != nil)
    #expect(throws: (any Error).self) { try s.set(AppRule(bundleID: "x", deviceUID: "y")) }
}
