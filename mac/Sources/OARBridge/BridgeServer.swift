import Foundation

/// The app's end of bridge.sock. Each connected native host is one browser running the
/// extension. State is published on the main queue; replies to requests are matched on
/// the socket queue, so a caller may wait for one on main without deadlocking.
public final class BridgeServer {
    public struct Browser {
        public let id: Int                 // per connection, never reused
        public var bundleID = ""           // from the host's `host` message ("" = unknown)
        public var hello: HelloMessage?
        public var mixer: MixerState?
        public var levels: [String: TabLevel] = [:]
        public var connectedAt = Date()
    }

    let server: LineServer
    /// Main-queue state.
    public private(set) var browsers: [Int: Browser] = [:]
    public var onChange: (() -> Void)?
    public var onLevels: (() -> Void)?
    /// A host said which browser it serves (main queue): the app sends it browser-specific state.
    public var onBrowserIdentified: ((Browser) -> Void)?
    /// What the app last asked for, sent to every host as it connects.
    public private(set) var metersOn = false
    public private(set) var sentLog: [String] = [] // last few app→extension messages (debug)

    let lock = NSLock()
    var nextID = 1
    var pending: [Int: (conn: Int, done: (Result<Any?, Error>) -> Void)] = [:]
    // Socket queue only:
    var nextConn = 1
    var connIDs: [ObjectIdentifier: Int] = [:]
    var conns: [Int: Connection] = [:]

    public init(path: String = Paths.bridgeSocket) {
        server = LineServer(path: path, label: "oar.bridge")
        server.onConnect = { [weak self] c in
            guard let self else { return }
            let id = nextConn; nextConn += 1
            connIDs[ObjectIdentifier(c)] = id
            conns[id] = c
            // Always say it: a host that outlived an earlier app instance may still be streaming.
            c.sendLine(["type": "meters", "on": self.metersOnLocked])
            DispatchQueue.main.async { self.browsers[id] = Browser(id: id); self.onChange?() }
        }
        server.onDisconnect = { [weak self] c in
            guard let self, let id = connIDs.removeValue(forKey: ObjectIdentifier(c)) else { return }
            conns[id] = nil
            lock.lock()
            let dropped = pending.filter { $0.value.conn == id }
            for k in dropped.keys { pending[k] = nil }
            lock.unlock()
            for (_, p) in dropped { p.done(.failure(ControlError("browser disconnected"))) }
            DispatchQueue.main.async { self.browsers[id] = nil; self.onChange?() }
        }
        server.onLine = { [weak self] c, line in self?.handle(c, line) }
    }

    public func start() throws { try server.start() }
    public func stop() { server.stop() }

    var metersFlag = false
    var metersOnLocked: Bool { lock.lock(); defer { lock.unlock() }; return metersFlag }

    /// Every tab from every connected browser, with the browser it belongs to.
    public var tabs: [(browser: Int, row: TabRow)] {
        browsers.values.sorted { $0.id < $1.id }.flatMap { b in (b.mixer?.rows ?? []).map { (b.id, $0) } }
    }
    public var connected: Bool { !browsers.isEmpty }
    public var allDevices: [String] {
        var seen = Set<String>()
        return browsers.values.sorted { $0.id < $1.id }.flatMap { $0.mixer?.devices ?? [] }.map(\.label).filter { seen.insert($0).inserted }
    }

    func handle(_ c: Connection, _ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if let id = obj["id"] as? Int, obj["ok"] != nil {
            lock.lock(); let p = pending.removeValue(forKey: id); lock.unlock()
            if obj["ok"] as? Bool == true { p?.done(.success(obj["result"])) }
            else { p?.done(.failure(ControlError((obj["error"] as? String) ?? "request failed"))) }
            return
        }
        guard let key = connIDs[ObjectIdentifier(c)] else { return }
        let dec = JSONDecoder()
        switch obj["type"] as? String {
        case "mixer":
            guard let m = try? dec.decode(MixerState.self, from: line) else { return }
            DispatchQueue.main.async { self.browsers[key]?.mixer = m; self.onChange?() }
        case "levels":
            // Levels already in flight when meters went off would leave stale bars.
            guard metersOnLocked, let m = try? dec.decode(LevelsMessage.self, from: line) else { return }
            DispatchQueue.main.async { self.browsers[key]?.levels = m.levels; self.onLevels?() }
        case "hello":
            guard let m = try? dec.decode(HelloMessage.self, from: line) else { return }
            DispatchQueue.main.async { self.browsers[key]?.hello = m; self.onChange?() }
        case "host":
            let bundle = obj["browser"] as? String ?? ""
            DispatchQueue.main.async {
                guard self.browsers[key] != nil else { return }
                self.browsers[key]!.bundleID = bundle
                self.onChange?()
                self.onBrowserIdentified?(self.browsers[key]!)
            }
        default: break
        }
    }

    /// Tells every browser to start/stop the 10 Hz levels stream.
    public func setMeters(_ on: Bool) {
        lock.lock(); metersFlag = on; lock.unlock()
        metersOn = on
        if !on { for k in browsers.keys { browsers[k]?.levels = [:] } } // no stale bars next time
        note("meters \(on ? "on" : "off")")
        server.broadcast(["type": "meters", "on": on])
    }

    public func broadcast(_ object: [String: Any]) { note("\(object["type"] ?? "?")"); server.broadcast(object) }

    func note(_ s: String) {
        sentLog.append("\(ISO8601DateFormatter().string(from: Date())) \(s)")
        if sentLog.count > 20 { sentLog.removeFirst(sentLog.count - 20) }
    }

    /// Sends a request to one browser and calls back (on the socket queue).
    public func request(_ browser: Int, _ fields: [String: Any], timeout: TimeInterval = 3,
                        completion: @escaping (Result<Any?, Error>) -> Void) {
        lock.lock(); let id = nextID; nextID += 1; pending[id] = (browser, completion); lock.unlock()
        var msg = fields; msg["id"] = id
        note("\(fields["type"] ?? "?")\(fields["on"].map { " \($0)" } ?? "")")
        server.queue.async { [weak self] in
            guard let self else { return }
            guard let c = conns[browser] else { finish(id, .failure(ControlError("browser disconnected"))); return }
            c.sendLine(msg)
            server.queue.asyncAfter(deadline: .now() + timeout) { self.finish(id, .failure(ControlError("no reply from Chrome within \(Int(timeout)) s"))) }
        }
    }

    func finish(_ id: Int, _ r: Result<Any?, Error>) {
        lock.lock(); let p = pending.removeValue(forKey: id); lock.unlock()
        p?.done(r)
    }

    /// Blocking form for `oarctl` (call from main; replies arrive on the socket queue).
    public func requestSync(_ browser: Int, _ fields: [String: Any], timeout: TimeInterval = 3) throws -> Any? {
        let sem = DispatchSemaphore(value: 0)
        var result: Result<Any?, Error> = .failure(ControlError("no reply"))
        request(browser, fields, timeout: timeout) { result = $0; sem.signal() }
        sem.wait()
        return try result.get()
    }
}
