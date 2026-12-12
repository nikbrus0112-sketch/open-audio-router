import Foundation

public enum Paths {
    public static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenAudioRouter", isDirectory: true)
    }
    public static var controlSocket: String { support.appendingPathComponent("control.sock").path }
    /// `OAR_BRIDGE_SOCKET` overrides the path (host relay tests use a fake app socket).
    public static var bridgeSocket: String {
        ProcessInfo.processInfo.environment["OAR_BRIDGE_SOCKET"] ?? support.appendingPathComponent("bridge.sock").path
    }
    public static var logs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OpenAudioRouter", isDirectory: true)
    }
    public static var instanceLock: String { support.appendingPathComponent("app.lock").path }

    public static func ensureSupport() throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
}

/// Writes to a closed socket must return EPIPE, not kill the process. Call once at startup.
public func ignoreSIGPIPE() { signal(SIGPIPE, SIG_IGN) }

/// Single instance: an exclusive lock held for the life of the process.
/// Returns false if another process already holds it.
public func acquireInstanceLock(_ path: String = Paths.instanceLock) -> Bool {
    try? Paths.ensureSupport()
    let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return true } // can't lock: don't refuse to start
    if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
    return true // fd intentionally kept open
}

func makeAddress(_ path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw SocketError("socket path too long: \(path)") }
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        buf.copyBytes(from: bytes)
        buf[bytes.count] = 0
    }
    return addr
}

public struct SocketError: Error, CustomStringConvertible {
    public let description: String
    init(_ d: String) { description = d }
    static func errno(_ what: String) -> SocketError { SocketError("\(what): \(String(cString: strerror(Foundation.errno)))") }
}

/// Serialises a reply, refusing values JSONSerialization would raise on (NaN, ±inf).
public func encodeLine(_ object: Any) -> Data? {
    // Validate scalars by wrapping them: a bare NaN/inf would raise inside data(withJSONObject:).
    guard JSONSerialization.isValidJSONObject(object) || JSONSerialization.isValidJSONObject([object]),
          var d = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]) else { return nil }
    d.append(0x0A)
    return d
}

/// One accepted connection. All state lives on the server's queue; writes are
/// non-blocking with a buffer, so a client that stops reading can't stall the others.
public final class Connection {
    public let fd: Int32
    let queue: DispatchQueue
    var inbuf = Data()
    var outbuf = Data()
    var readSource: DispatchSourceRead?
    var writeSource: DispatchSourceWrite?
    var closed = false
    /// A client this far behind is dropped.
    static let maxBuffered = 32 << 20

    init(fd: Int32, queue: DispatchQueue) { self.fd = fd; self.queue = queue }

    /// Thread-safe: queues the bytes and flushes on the server queue.
    public func send(_ data: Data) {
        queue.async { [self] in
            guard !closed else { return }
            outbuf.append(data)
            if outbuf.count > Self.maxBuffered { close(); return }
            flush()
        }
    }

    public func sendLine(_ object: Any) {
        guard let d = encodeLine(object) else { NSLog("oar: dropped a reply that isn't valid JSON"); return }
        send(d)
    }

    func flush() {
        while !outbuf.isEmpty {
            let n = outbuf.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
            if n > 0 { outbuf.removeSubrange(0..<n); continue }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN {
                if writeSource == nil {
                    let w = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
                    w.setEventHandler { [weak self] in self?.flush() }
                    writeSource = w
                    w.resume()
                }
                return
            }
            close(); return // EPIPE etc.
        }
        writeSource?.cancel()
        writeSource = nil
    }

    /// Call on the server queue (or via `queue.async`). The fd closes in the read source's cancel handler.
    public func close() {
        guard !closed else { return }
        closed = true
        writeSource?.cancel(); writeSource = nil
        readSource?.cancel()
    }
}

/// A Unix-domain stream socket server (mode 0600) delivering newline-delimited lines.
/// Callbacks run on the server's private queue.
public final class LineServer {
    public let path: String
    public let queue: DispatchQueue
    var acceptSource: DispatchSourceRead?
    var boundInode: ino_t = 0
    var connections: [ObjectIdentifier: Connection] = [:]
    public var onLine: ((Connection, Data) -> Void)?
    public var onConnect: ((Connection) -> Void)?
    public var onDisconnect: ((Connection) -> Void)?
    /// A line longer than this drops the client.
    public var maxLine = 16 << 20

    public init(path: String, label: String) {
        self.path = path
        queue = DispatchQueue(label: label)
    }

    public func start() throws {
        try Paths.ensureSupport()
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.errno("socket") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var addr = try makeAddress(path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = SocketError.errno("bind \(path)"); Darwin.close(fd); throw e }
        var st = stat()
        if stat(path, &st) == 0 { boundInode = st.st_ino }
        guard chmod(path, 0o600) == 0, listen(fd, SOMAXCONN) == 0 else {
            let e = SocketError.errno("listen \(path)"); Darwin.close(fd); unlink(path); throw e
        }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.acceptOne(fd) }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        acceptSource = src
    }

    /// Never blocks the caller (safe from the main thread while handlers wait on main).
    public func stop() {
        // Only remove the path if it's still our socket: a newer instance may have bound it already.
        var st = stat()
        if stat(path, &st) == 0 && st.st_ino == boundInode { unlink(path) }
        let src = acceptSource
        acceptSource = nil
        queue.async { [self] in
            src?.cancel()
            connections.values.forEach { $0.close() }
        }
    }

    /// Sends a line to every connected client.
    public func broadcast(_ object: Any) {
        guard let d = encodeLine(object) else { return }
        queue.async { [self] in connections.values.forEach { $0.send(d) } }
    }

    public var connectionCount: Int { queue.sync { connections.count } }

    func acceptOne(_ listenFD: Int32) {
        let cfd = accept(listenFD, nil, nil)
        guard cfd >= 0 else { return }
        var on: Int32 = 1
        // Fails with EINVAL if the peer already hung up; such a client gets nothing.
        guard setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            Darwin.close(cfd); return
        }
        _ = fcntl(cfd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(cfd, F_SETFL, fcntl(cfd, F_GETFL) | O_NONBLOCK)
        let conn = Connection(fd: cfd, queue: queue)
        let id = ObjectIdentifier(conn)
        let src = DispatchSource.makeReadSource(fileDescriptor: cfd, queue: queue)
        src.setEventHandler { [weak self, unowned conn] in
            guard let self else { return }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(cfd, &chunk, chunk.count)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            if n <= 0 { conn.close(); return }
            conn.inbuf.append(contentsOf: chunk[0..<n])
            while !conn.closed, let nl = conn.inbuf.firstIndex(of: 0x0A) {
                let line = Data(conn.inbuf[conn.inbuf.startIndex..<nl])
                conn.inbuf.removeSubrange(conn.inbuf.startIndex...nl)
                if !line.isEmpty { self.onLine?(conn, line) }
            }
            if conn.inbuf.count > self.maxLine { conn.close() }
        }
        src.setCancelHandler { [weak self] in
            Darwin.close(cfd)
            guard let self, let c = self.connections.removeValue(forKey: id) else { return }
            self.onDisconnect?(c)
        }
        conn.readSource = src
        connections[id] = conn
        src.resume()
        onConnect?(conn)
    }
}

/// Blocking client: connect, send one line, read one line.
public enum LineClient {
    public struct NotRunning: Error, CustomStringConvertible { public let description: String }

    public static func connect(_ path: String, timeout: Int = 5) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.errno("socket") }
        var addr = try makeAddress(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else {
            let e = String(cString: strerror(errno)); Darwin.close(fd)
            throw NotRunning(description: "connect \(path): \(e)")
        }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    public static func writeAll(_ fd: Int32, _ d: Data) throws {
        var off = 0
        while off < d.count {
            let n = d.withUnsafeBytes { write(fd, $0.baseAddress! + off, $0.count - off) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw SocketError.errno("write") }
            off += n
        }
    }

    public static func request(_ path: String, _ object: Any, timeout: Int = 5) throws -> Any {
        let fd = try connect(path, timeout: timeout)
        defer { Darwin.close(fd) }
        var d = try JSONSerialization.data(withJSONObject: object)
        d.append(0x0A)
        try writeAll(fd, d)
        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while !reply.contains(0x0A) {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n == 0 { throw SocketError("connection closed before a reply") }
            if n < 0 { throw errno == EAGAIN ? SocketError("no reply within \(timeout) s") : SocketError.errno("read") }
            reply.append(contentsOf: chunk[0..<n])
        }
        return try JSONSerialization.jsonObject(with: reply.prefix { $0 != 0x0A }, options: [.fragmentsAllowed])
    }
}
