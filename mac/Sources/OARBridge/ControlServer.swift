import Foundation

/// One control command: `{"cmd": "...", "args": [...], ...extra}`.
public struct ControlRequest {
    public let cmd: String
    public let args: [String]
    public let body: [String: Any]
    public func arg(_ i: Int) throws -> String {
        guard i < args.count else { throw ControlError("\(cmd): missing argument \(i + 1)") }
        return args[i]
    }
}

public struct ControlError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

/// The app's local control socket used by `oarctl`. Handlers run on the main thread;
/// the socket queue never waits for main, so quitting mid-request can't deadlock.
public final class ControlServer {
    let server: LineServer
    public var handler: (ControlRequest) throws -> Any? = { r in throw ControlError("unknown command: \(r.cmd)") }

    public init(path: String = Paths.controlSocket) {
        server = LineServer(path: path, label: "oar.control")
        server.onLine = { [weak self] conn, line in self?.handle(conn, line) }
    }

    public func start() throws { try server.start() }
    public func stop() { server.stop() }

    func handle(_ conn: Connection, _ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let cmd = obj["cmd"] as? String else {
            conn.sendLine(["ok": false, "error": "bad request"] as [String: Any]); return
        }
        let args = (obj["args"] as? [Any])?.map { ($0 as? String) ?? "\($0)" } ?? []
        let req = ControlRequest(cmd: cmd, args: args, body: obj)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            var reply: [String: Any]
            do { reply = ["ok": true, "result": try self.handler(req) ?? NSNull()] }
            catch { reply = ["ok": false, "error": "\(error)"] }
            if encodeLine(reply) == nil { reply = ["ok": false, "error": "\(cmd): reply contains a value JSON can't hold"] }
            conn.sendLine(reply)
        }
    }
}
