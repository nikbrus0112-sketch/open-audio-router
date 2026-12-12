import CoreAudio
import Foundation
import Testing
@testable import OARAudio
@testable import OARCore

final class FakeDevices: DeviceLookup {
    var list: [AudioDevice] = [AudioDevice(id: 1, uid: "out-1", name: "Headphones", transport: "usb", isDefault: false)]
    func device(uid: String) -> AudioDevice? { uid.isEmpty ? list.first { $0.isDefault } : list.first { $0.uid == uid } }
}
final class FakeApps: AppLookup {
    var list: [AudioApp] = []
    func app(_ bundleID: String) -> AudioApp? { list.first { $0.bundleID == bundleID } }
    func play(_ id: String) { list.append(AudioApp(bundleID: id, name: id, pids: [1], processObjectIDs: [UInt32(list.count + 10)], playing: true)) }
}
final class FakeRoute: Route {
    var deviceUID: String, processObjectIDs: [AudioObjectID], percent: Int
    var level: (rms: Float, peak: Float) = (0, 0)
    var stopped = false
    init(_ ids: [AudioObjectID], _ uid: String, _ p: Int) { processObjectIDs = ids; deviceUID = uid; percent = p }
    func setDevice(_ uid: String) throws { deviceUID = uid }
    func setProcesses(_ ids: [AudioObjectID]) throws { processObjectIDs = ids }
    func setGain(_ p: Int) { percent = p }
    func stop() { stopped = true }
}

func makeManager() -> (RouteManager, FakeDevices, FakeApps, () -> [String]) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("oar-rm-\(UUID()).json")
    var made: [String] = []
    let d = FakeDevices(), a = FakeApps()
    let m = RouteManager(store: RuleStore(url: url), devices: d, processes: a) { b, ids, uid, p in
        made.append(b); return FakeRoute(ids, uid, p)
    }
    return (m, d, a, { made })
}

@Test func guardStopsBrowserAutoRoute() throws {
    let (m, _, apps, made) = makeManager()
    apps.play("com.google.Chrome"); apps.play("com.spotify.client")
    try m.setRule(AppRule(bundleID: "com.google.Chrome", deviceUID: "out-1"))
    try m.setRule(AppRule(bundleID: "com.spotify.client", deviceUID: "out-1"))
    #expect(made() == ["com.spotify.client"])
    #expect(m.status("com.google.Chrome") == .guarded)
    #expect(m.status("com.spotify.client") == .active)

    m.routeAllBrowsers = ["com.google.Chrome"] // opt in
    #expect(made().contains("com.google.Chrome"))
    #expect(m.status("com.google.Chrome") == .active)

    m.routeAllBrowsers = [] // opt out again tears it down
    #expect(m.routes["com.google.Chrome"] == nil)
    #expect(m.status("com.google.Chrome") == .guarded)
}

@Test func browserWithoutRuleShowsGuarded() {
    let (m, _, _, _) = makeManager()
    #expect(m.status("com.brave.Browser") == .guarded)
    #expect(m.status("com.spotify.client") == .none)
}

@Test func deviceMissingAndRestored() throws {
    let (m, devs, apps, _) = makeManager()
    apps.play("afplay")
    try m.setRule(AppRule(bundleID: "afplay", deviceUID: "out-1", percent: 150))
    #expect(m.status("afplay") == .active)
    let saved = devs.list
    devs.list = []; m.reconcile()
    #expect(m.status("afplay") == .deviceMissing && m.routes.isEmpty)
    devs.list = saved; m.reconcile()
    #expect(m.status("afplay") == .active && m.routes["afplay"]?.percent == 150)
}

@Test func failedRouteRetriesAfterAppRestart() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("oar-rm-\(UUID()).json")
    var fail = true
    let d = FakeDevices(), a = FakeApps()
    let m = RouteManager(store: RuleStore(url: url), devices: d, processes: a) { _, ids, uid, p in
        if fail { throw AudioError("refused") }
        return FakeRoute(ids, uid, p)
    }
    a.play("afplay")
    try m.setRule(AppRule(bundleID: "afplay", deviceUID: "out-1"))
    #expect(m.status("afplay") == .failed)
    fail = false
    m.reconcile()
    #expect(m.status("afplay") == .failed) // no retry loop while nothing changed
    a.list = []; m.reconcile()             // app quits
    a.play("afplay"); m.reconcile()        // and plays again
    #expect(m.status("afplay") == .active)
}

@Test func realRouterFailureCleansUp() {
    // A device that doesn't exist: init throws, and deinit cleans up without a double free.
    for _ in 0..<3 {
        #expect(throws: (any Error).self) {
            try AppRouter(bundleID: "x", processObjectIDs: [], deviceUID: "no-such-device-uid", percent: 100)
        }
    }
}

@Test func emptyDeviceFollowsSystemDefault() throws {
    let (m, devs, apps, _) = makeManager()
    devs.list.append(AudioDevice(id: 2, uid: "spk", name: "Speakers", transport: "builtin", isDefault: true))
    apps.play("com.spotify.client")
    try m.setRule(AppRule(bundleID: "com.spotify.client", deviceUID: "", percent: 150))
    #expect(m.routes["com.spotify.client"]?.deviceUID == "spk" && m.status("com.spotify.client") == .active)
    devs.list[1].isDefault = false; devs.list[0].isDefault = true // default moves to Headphones
    m.reconcile()
    #expect(m.routes["com.spotify.client"]?.deviceUID == "out-1")
}

final class FlakyRoute: Route {
    var deviceUID: String, processObjectIDs: [AudioObjectID], percent: Int
    var level: (rms: Float, peak: Float) = (0, 0)
    init(_ ids: [AudioObjectID], _ uid: String, _ p: Int) { processObjectIDs = ids; deviceUID = uid; percent = p }
    func setDevice(_ uid: String) throws { if uid == "airplay" { throw NSError(domain: "x", code: 1) }; deviceUID = uid }
    func setProcesses(_ ids: [AudioObjectID]) throws { processObjectIDs = ids }
    func setGain(_ p: Int) { percent = p }
    func stop() {}
}

@Test func failedDefaultRouteRetriesWhenDefaultMovesBack() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("oar-rm-\(UUID()).json")
    let d = FakeDevices(), a = FakeApps()
    d.list = [AudioDevice(id: 2, uid: "spk", name: "Speakers", transport: "builtin", isDefault: true),
              AudioDevice(id: 3, uid: "airplay", name: "TV", transport: "airplay", isDefault: false)]
    let m = RouteManager(store: RuleStore(url: url), devices: d, processes: a) { _, ids, uid, p in
        if uid == "airplay" { throw NSError(domain: "x", code: 1) }
        return FlakyRoute(ids, uid, p)
    }
    a.play("com.spotify.client")
    try m.setRule(AppRule(bundleID: "com.spotify.client", deviceUID: "", percent: 150))
    #expect(m.status("com.spotify.client") == .active)
    d.list[0].isDefault = false; d.list[1].isDefault = true; m.reconcile()  // default → AirPlay, fails
    #expect(m.status("com.spotify.client") == .failed)
    d.list[0].isDefault = true; d.list[1].isDefault = false; m.reconcile()  // back to speakers
    #expect(m.status("com.spotify.client") == .active && m.routes["com.spotify.client"]?.deviceUID == "spk")
}
