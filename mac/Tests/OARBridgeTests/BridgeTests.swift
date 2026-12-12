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
