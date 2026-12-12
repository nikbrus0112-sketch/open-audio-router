import Foundation
import Testing
@testable import OARBridge

@Test func framingRoundTrip() {
    let msgs = [Data(#"{"type":"hello"}"#.utf8), Data(), Data(repeating: 0x61, count: 1 << 20)] // incl. 1 MB
    var stream = Data()
    for m in msgs { stream.append(Framing.encode(m)) }
    #expect(stream.prefix(4) == Data([16, 0, 0, 0])) // little-endian length
    var dec = Framing.Decoder()
    #expect(dec.feed(stream) == msgs)
}

@Test func framingSplitReads() {
    let msgs = (0..<50).map { Data(#"{"n":\#($0),"pad":"\#(String(repeating: "x", count: $0 * 37))"}"#.utf8) }
    var stream = Data()
    for m in msgs { stream.append(Framing.encode(m)) }
    var dec = Framing.Decoder()
    var out: [Data] = []
    var i = 0, step = 1
    while i < stream.count { // reads of 1, 2, 3 … bytes, splitting headers and bodies everywhere
        let j = min(stream.count, i + step)
        out += dec.feed(stream.subdata(in: i..<j))
        i = j; step = step % 97 + 1
    }
    #expect(out == msgs)
}

let protocolDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/protocol")

/// JSON equality ignoring keys whose value is null (Swift omits nil optionals).
func normalized(_ data: Data) throws -> NSDictionary {
    func strip(_ v: Any) -> Any {
        if let d = v as? [String: Any] { return d.filter { !($0.value is NSNull) }.mapValues(strip) }
        if let a = v as? [Any] { return a.map(strip) }
        return v
    }
    return strip(try JSONSerialization.jsonObject(with: data)) as! NSDictionary
}

func roundTrips<T: Codable>(_ type: T.Type, _ file: String) throws -> Bool {
    let data = try Data(contentsOf: protocolDir.appendingPathComponent(file + ".json"))
    let back = try JSONEncoder().encode(try JSONDecoder().decode(T.self, from: data))
    return try normalized(data).isEqual(normalized(back))
}

@Test func protocolFixturesDecodeAndEncodeIdentically() throws {
    #expect(try roundTrips(MixerState.self, "mixer"))
    #expect(try roundTrips(LevelsMessage.self, "levels"))
    #expect(try roundTrips(HelloMessage.self, "hello"))
    #expect(try roundTrips(MetersMessage.self, "meters"))
    for r in ["setSiteDevice", "setVolume", "activateTab", "allRouted", "setForceDevice"] {
        #expect(try roundTrips(BridgeRequest.self, "request-" + r), "request-\(r)")
    }
    #expect(try roundTrips(BridgeResponse.self, "response-error"))
    let m = try JSONDecoder().decode(MixerState.self, from: Data(contentsOf: protocolDir.appendingPathComponent("mixer.json")))
    #expect(m.rows.map(\.tabId) == [12, 7] && m.rows[1].canBoost && m.rows[0].status == "ok")
}

@Test func mixerSkipsMalformedRows() throws {
    // A page can make the extension report a non-string status; only that row is dropped.
    let full = try Data(contentsOf: protocolDir.appendingPathComponent("mixer.json"))
    var obj = try JSONSerialization.jsonObject(with: full) as! [String: Any]
    var rows = obj["rows"] as! [[String: Any]]
    rows[0]["status"] = 42
    obj["rows"] = rows
    let m = try JSONDecoder().decode(MixerState.self, from: JSONSerialization.data(withJSONObject: obj))
    #expect(m.rows.map(\.tabId) == [7])
}

@Test func bridgeSaysMetersOnConnectAndLearnsBrowser() async throws {
    let path = NSTemporaryDirectory() + "oar-bridge-\(getpid()).sock"
    let server = BridgeServer(path: path)
    try server.start()
    defer { server.stop() }
    let fd = try LineClient.connect(path)
    defer { close(fd) }
    var buf = [UInt8](repeating: 0, count: 256)
    let n = read(fd, &buf, buf.count)
    let first = try JSONSerialization.jsonObject(with: Data(buf[0..<max(0, n)]).split(separator: 0x0A)[0]) as! [String: Any]
    #expect(first["type"] as? String == "meters" && first["on"] as? Bool == false)
    try LineClient.writeAll(fd, Data(#"{"type":"host","browser":"com.google.Chrome","pid":1}"#.utf8 + [0x0A]))
    var seen = ""
    for _ in 0..<100 {
        seen = await MainActor.run { server.browsers.values.first?.bundleID ?? "" }
        if !seen.isEmpty { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(seen == "com.google.Chrome")
}
