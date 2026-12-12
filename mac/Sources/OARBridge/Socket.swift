import Foundation

public enum Paths {
    public static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenAudioRouter", isDirectory: true)
    }
    public static var controlSocket: String { support.appendingPathComponent("control.sock").path }
    public static var bridgeSocket: String { support.appendingPathComponent("bridge.sock").path }

    public static func ensureSupport() throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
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

/// One accepted connection. Reads newline-delimited messages; writes are blocking and whole.
public final class Connection {
    public let fd: Int32
    var buffer = Data()
    var source: DispatchSourceRead?
    let writeLock = NSLock()
    public var onClose: (() -> Void)?

    init(fd: Int32) { self.fd = fd }

    public func send(_ data: Data) {
        writeLock.lock(); defer { writeLock.unlock() }
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { if errno == EINTR { continue }; return }
                off += n
            }
        }
    }

    public func sendLine(_ object: Any) {
        guard var d = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]) else { return }
        d.append(0x0A)
        send(d)
    }

    public func close() {
        source?.cancel()
        source = nil
    }
}

/// A Unix-domain stream socket server (mode 0600) delivering newline-delimited lines.
public final class LineServer {
    public let path: String
    let queue: DispatchQueue
    var fd: Int32 = -1
    var acceptSource: DispatchSourceRead?
    public private(set) var connections: [ObjectIdentifier: Connection] = [:]
    public var onLine: ((Connection, Data) -> Void)?
    public var onConnect: ((Connection) -> Void)?
    public var onDisconnect: ((Connection) -> Void)?

    public init(path: String, label: String) {
        self.path = path
        queue = DispatchQueue(label: label)
    }

    public func start() throws {
        try Paths.ensureSupport()
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.errno("socket") }
        var addr = try makeAddress(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { throw SocketError.errno("bind \(path)") }
        chmod(path, 0o600)
        guard listen(fd, 8) == 0 else { throw SocketError.errno("listen") }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.acceptOne() }
        src.resume()
        acceptSource = src
    }

    public func stop() {
        acceptSource?.cancel()
        queue.sync { for c in connections.values { c.close() } }
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        unlink(path)
    }

    /// Sends a line to every connected client.
    public func broadcast(_ object: Any) {
        queue.async { for c in self.connections.values { c.sendLine(object) } }
    }

    func acceptOne() {
        let cfd = accept(fd, nil, nil)
        guard cfd >= 0 else { return }
        var on: Int32 = 1
        setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let conn = Connection(fd: cfd)
        let src = DispatchSource.makeReadSource(fileDescriptor: cfd, queue: queue)
        src.setEventHandler { [weak self, weak conn] in
            guard let self, let conn else { return }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(cfd, &chunk, chunk.count)
            if n <= 0 { conn.close(); return }
            conn.buffer.append(contentsOf: chunk[0..<n])
            while let nl = conn.buffer.firstIndex(of: 0x0A) {
                let line = conn.buffer[conn.buffer.startIndex..<nl]
                conn.buffer.removeSubrange(conn.buffer.startIndex...nl)
                if !line.isEmpty { self.onLine?(conn, Data(line)) }
            }
        }
        src.setCancelHandler { [weak self] in
            Darwin.close(cfd)
            guard let self else { return }
            self.connections[ObjectIdentifier(conn)] = nil
            self.onDisconnect?(conn)
        }
        conn.source = src
        connections[ObjectIdentifier(conn)] = conn
        src.resume()
        onConnect?(conn)
    }
}

/// Blocking client: connect, send one line, read one line.
public enum LineClient {
    public static func connect(_ path: String, timeout: Int = 5) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.errno("socket") }
        var addr = try makeAddress(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { Darwin.close(fd); throw SocketError.errno("connect \(path)") }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    public static func request(_ path: String, _ object: Any, timeout: Int = 5) throws -> Any {
        let fd = try connect(path, timeout: timeout)
        defer { Darwin.close(fd) }
        var d = try JSONSerialization.data(withJSONObject: object)
        d.append(0x0A)
        let sent = d.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        guard sent == d.count else { throw SocketError.errno("write") }
        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while !reply.contains(0x0A) {
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { throw SocketError(n == 0 ? "connection closed" : "no reply within \(timeout) s") }
            reply.append(contentsOf: chunk[0..<n])
        }
        return try JSONSerialization.jsonObject(with: reply.prefix { $0 != 0x0A }, options: [.fragmentsAllowed])
    }
}
