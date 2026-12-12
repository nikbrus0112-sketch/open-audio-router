import Foundation
import OARBridge

// Chrome native messaging host: relays Chrome's framed JSON on stdin/stdout to the
// app's bridge.sock (one JSON object per line) and back. Retries the socket every 2 s
// while the app isn't running, keeping only the latest `hello` and `mixer` to replay.
// On each connect it first tells the app which browser started it (`host` message).
// Exits when Chrome closes stdin. Never prints anything but protocol frames to stdout.

ignoreSIGPIPE()
try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
let logURL = ProcessInfo.processInfo.environment["OAR_HOST_LOG"].map { URL(fileURLWithPath: $0) }
    ?? Paths.logs.appendingPathComponent("host.log")
let logHandle: FileHandle? = {
    if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
    let h = try? FileHandle(forWritingTo: logURL); _ = try? h?.seekToEnd(); return h
}()
func log(_ s: String) { logHandle?.write(Data("\(Date()) [\(getpid())] \(s)\n".utf8)) }

let lock = NSLock()
var sock: Int32 = -1
var latestMixer: Data?
var latestHello: Data?
let outLock = NSLock()

/// Bundle ID of the browser that launched us (our parent process), if it's an app.
let browserBundleID: String = {
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(getppid(), &buf, UInt32(buf.count)) > 0 else { return "" }
    var url = URL(fileURLWithPath: String(cString: buf))
    while url.path != "/" {
        if url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier { return id }
        url.deleteLastPathComponent()
    }
    return ""
}()
let hostMessage = try! JSONSerialization.data(withJSONObject: ["type": "host", "browser": browserBundleID, "pid": Int(getppid())])

func writeStdout(_ frame: Data) {
    outLock.lock(); defer { outLock.unlock() }
    frame.withUnsafeBytes { raw in
        var off = 0
        while off < raw.count {
            let n = write(1, raw.baseAddress! + off, raw.count - off)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { log("stdout closed"); exit(0) }
            off += n
        }
    }
}

/// A JSON line for the socket: Chrome's JSON is compact, but re-encode if it has a raw newline.
func line(_ msg: Data) -> Data {
    var d = msg
    if d.contains(0x0A), let obj = try? JSONSerialization.jsonObject(with: d), let re = try? JSONSerialization.data(withJSONObject: obj) { d = re }
    d.append(0x0A)
    return d
}

/// Writes under `lock`, so a replay on reconnect can't land after a newer message.
func sendToAppLocked(_ msg: Data) -> Bool {
    guard sock >= 0 else { return false }
    do { try LineClient.writeAll(sock, line(msg)); return true } catch { return false }
}

// Socket side: connect (retrying), replay the latest mixer, relay lines to Chrome.
Thread.detachNewThread {
    var announced = false
    while true {
        guard let fd = try? LineClient.connect(Paths.bridgeSocket, timeout: 0) else {
            if !announced { log("app not running; retrying every 2 s"); announced = true }
            Thread.sleep(forTimeInterval: 2)
            continue
        }
        var tv = timeval(tv_sec: 0, tv_usec: 0) // no read timeout: the app may be quiet for long
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        lock.lock()
        sock = fd
        for m in [hostMessage, latestHello, latestMixer] { if let m { _ = sendToAppLocked(m) } }
        lock.unlock()
        log("connected to app (browser \(browserBundleID.isEmpty ? "unknown" : browserBundleID))")
        announced = false
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            buf.append(contentsOf: chunk[0..<n])
            while let nl = buf.firstIndex(of: 0x0A) {
                let msg = Data(buf[buf.startIndex..<nl])
                buf.removeSubrange(buf.startIndex...nl)
                if msg.isEmpty { continue }
                if msg.count > Framing.maxToChrome { log("dropped a \(msg.count)-byte message (Chrome's limit is 1 MB)"); continue }
                writeStdout(Framing.encode(msg))
            }
        }
        lock.lock(); sock = -1; lock.unlock()
        close(fd)
        log("app disconnected")
    }
}

// Chrome side: read frames until stdin closes.
log("started by \(CommandLine.arguments.dropFirst().joined(separator: " "))")
var decoder = Framing.Decoder()
var chunk = [UInt8](repeating: 0, count: 65536)
while true {
    let n = read(0, &chunk, chunk.count)
    if n < 0 && errno == EINTR { continue }
    if n <= 0 { break }
    for msg in decoder.feed(Data(chunk[0..<n])) {
        let type = (try? JSONSerialization.jsonObject(with: msg) as? [String: Any])?["type"] as? String
        lock.lock()
        if type == "mixer" { latestMixer = msg }
        if type == "hello" { latestHello = msg }
        _ = sendToAppLocked(msg) // while disconnected, only the latest hello and mixer are kept
        lock.unlock()
    }
}
log("stdin closed; exiting")
exit(0)
