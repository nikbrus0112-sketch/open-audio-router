import Foundation
import Testing
@testable import OARBridge

func tempSocket() -> String { "/tmp/oar-test-\(UUID().uuidString.prefix(8)).sock" }

func echoServer(_ path: String) throws -> LineServer {
    let s = LineServer(path: path, label: "test")
    s.onLine = { conn, line in conn.sendLine(["echo": String(decoding: line, as: UTF8.self)]) }
    try s.start()
    return s
}

@Test func clientHangsUpBeforeReply() throws {
    ignoreSIGPIPE()
    let path = tempSocket()
    let s = try echoServer(path)
    defer { s.stop() }
    for _ in 0..<20 { // the server must survive writing to a closed peer
        let fd = try LineClient.connect(path)
        try LineClient.writeAll(fd, Data(String(repeating: "x", count: 1000).utf8 + [0x0A]))
        close(fd)
    }
    let r = try LineClient.request(path, ["ping": 1]) as? [String: Any]
    #expect(r?["echo"] as? String == #"{"ping":1}"#)
}

@Test func stalledClientDoesNotBlockOthers() throws {
    let path = tempSocket()
    let s = try echoServer(path)
    defer { s.stop() }
    let stalled = try LineClient.connect(path)
    defer { close(stalled) }
    let flood = Data((String(repeating: "y", count: 500) + "\n").utf8)
    for _ in 0..<400 { try LineClient.writeAll(stalled, flood) } // ~200 KB of replies it never reads
    Thread.sleep(forTimeInterval: 0.2)
    let r = try LineClient.request(path, ["k": "v"], timeout: 2) as? [String: Any]
    #expect(r != nil)
}

@Test func invalidJSONIsNotSent() {
    #expect(encodeLine(["level": -Double.infinity]) == nil)
    #expect(encodeLine(["level": 0.5]) != nil)
    #expect(encodeLine("pong") != nil)
    #expect(encodeLine(Double.nan) == nil)
    #expect(encodeLine(Double.infinity) == nil)
    #expect(encodeLine(0.25) != nil)
}

@Test func instanceLockIsExclusive() {
    let path = "/tmp/oar-lock-\(UUID().uuidString.prefix(8))"
    defer { unlink(path) }
    #expect(acquireInstanceLock(path))
    // flock locks are per open file description, so a second open in this process conflicts too.
    #expect(!acquireInstanceLock(path))
}
