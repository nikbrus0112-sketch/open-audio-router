import AppKit
import OARAudio
import OARBridge
import OARCore
import OARUI
import SwiftUI

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

final class AppDelegate: NSObject, NSApplicationDelegate {
    let control = ControlServer()
    let bridge = BridgeServer()
    let panel = PanelModel()
    let settingsWindow = SettingsController()
    var devices: DeviceMonitor!
    var processes: ProcessMonitor!
    var manager: RouteManager!
    var settings = AppSettings.load()

    func applicationWillFinishLaunching(_ note: Notification) {
        ignoreSIGPIPE()
        // Single instance: a lock file held for the app's lifetime (two launches at once can't both quit).
        if !acquireInstanceLock() { exit(0) }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        devices = DeviceMonitor()
        processes = ProcessMonitor()
        manager = RouteManager(store: RuleStore(), devices: devices, processes: processes)
        manager.routeAllBrowsers = Set(settings.routeAllBrowsers)
        panel.app = self
        settingsWindow.app = self
        devices.onChange = { [unowned self] in manager.reconcile(); refreshUI() }
        processes.onChange = { [unowned self] in manager.reconcile(); refreshUI() }
        manager.onChange = { [unowned self] in refreshUI() }
        bridge.onChange = { [unowned self] in refreshUI() }
        bridge.onLevels = { [unowned self] in panel.scheduleRebuild() }
        manager.reconcile()
        panel.rebuild()
        control.handler = { [unowned self] req in try self.command(req) }
        do { try control.start() } catch { NSLog("control socket: \(error)") }
        bridge.onBrowserIdentified = { [unowned self] b in sendAllRouted(b) }
        do { try bridge.start() } catch { NSLog("bridge socket: \(error)") }
    }

    func refreshUI() {
        panel.scheduleRebuild()
        if settingsWindow.isOpen { settingsWindow.rebuild() }
    }

    /// Opts a guarded browser in or out of native routing ("Route all of <browser>").
    func setRouteAll(_ id: String, _ on: Bool) throws {
        guard ChromeGuard.isGuardedBrowser(id) else { throw ControlError("\(id) isn't a guarded browser") }
        var set = Set(settings.routeAllBrowsers.filter { $0.lowercased() != id.lowercased() })
        if on { set.insert(id) }
        settings.routeAllBrowsers = set.sorted()
        try settings.save()
        manager.routeAllBrowsers = set
        for b in bridge.browsers.values { sendAllRouted(b) }
        refreshUI()
    }

    /// The MenuBarExtra's button in the menu bar.
    func statusButtons() -> [NSStatusBarButton] {
        func find(_ v: NSView?) -> [NSStatusBarButton] {
            guard let v else { return [] }
            if let b = v as? NSStatusBarButton { return [b] }
            return v.subviews.flatMap(find)
        }
        return NSApp.windows.flatMap { find($0.contentView) }
    }
    /// MenuBarExtra's button has no target/action (SwiftUI tracks the mouse itself), so a test
    /// "click" is a synthetic mouse down/up delivered to its window.
    func click(_ button: NSStatusBarButton) {
        guard let w = button.window else { return }
        let p = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            if type == .leftMouseDown { NSApp.postEvent(e, atStart: false) } else { NSApp.postEvent(e, atStart: false) }
        }
    }
    func statusButton() -> NSStatusBarButton? { statusButtons().first { $0.image != nil && $0.window?.isVisible == true } }

    func openSettings(_ pane: SettingsState.Pane? = nil) { settingsWindow.show(pane) }

    /// Whether the app routes this browser as a whole (the popup then says so).
    func allRouted(_ b: BridgeServer.Browser) -> Bool {
        !b.bundleID.isEmpty && ChromeGuard.isGuardedBrowser(b.bundleID) && ChromeGuard.mayRoute(b.bundleID, optedIn: manager.routeAllBrowsers)
    }

    func sendAllRouted(_ b: BridgeServer.Browser) {
        bridge.request(b.id, ["type": "allRouted", "on": allRouted(b)]) { _ in }
    }

    func applicationWillTerminate(_ note: Notification) {
        // The hosts outlive us, so the extension can't tell we're gone: clear its banner now.
        for b in bridge.browsers.values where allRouted(b) {
            _ = try? bridge.requestSync(b.id, ["type": "allRouted", "on": false], timeout: 0.5)
        }
        manager.stopAll()
        bridge.stop()
        control.stop()
    }

    /// A device by UID, or by name (normalized match, as Chrome labels are matched).
    func resolveDevice(_ s: String) throws -> AudioDevice {
        devices.refresh()
        if let d = devices.device(uid: s) { return d }
        if let i = DeviceNameMatcher.find(s, in: devices.devices.map(\.name)) { return devices.devices[i] }
        throw ControlError("no output device \(s)")
    }

    func command(_ req: ControlRequest) throws -> Any? {
        switch req.cmd {
        case "ping": return "pong \(appVersion)"
        case "quit":
            DispatchQueue.main.async { NSApp.terminate(nil) } // reply first
            return "bye"
        case "devices": return try jsonObject(devices.devices)
        case "apps":
            processes.refresh()
            return try jsonObject(processes.apps)
        case "route", "rule":
            // `route <bundle> <device> [percent]` and `rule set …` save a rule; it applies whenever the app plays.
            let a = req.cmd == "rule" ? Array(req.args.dropFirst()) : req.args
            if req.cmd == "rule", req.args.first == "delete" {
                try manager.deleteRule(try req.arg(1)); return "deleted \(req.args[1])"
            }
            if req.cmd == "rule", req.args.first != "set" { throw ControlError("usage: rule set|delete …") }
            guard a.count >= 2 else { throw ControlError("usage: \(req.cmd) <bundleID> <device UID or name> [percent]") }
            guard let percent = Int(a.count > 2 ? a[2] : "100") else { throw ControlError("percent must be a whole number, got \(a[2])") }
            // A UID that isn't connected is kept as is (it may be plugged in later).
            let dev = try? resolveDevice(a[1])
            processes.refresh()
            try manager.setRule(AppRule(bundleID: a[0], deviceUID: dev?.uid ?? a[1], deviceName: dev?.name ?? "", percent: percent))
            var reply: [String: Any] = ["bundleID": a[0], "device": dev?.name ?? a[1], "percent": Volume.clamp(Double(percent)), "status": manager.status(a[0]).rawValue]
            if dev == nil { reply["note"] = "no connected device has that UID or name; saved as a UID for later" }
            return reply
        case "unroute":
            let bundle = try req.arg(0)
            try manager.deleteRule(bundle)
            return "unrouted \(bundle)"
        case "tabs":
            var out: [String: Any] = ["connected": bridge.connected,
                                      "tabs": try bridge.tabs.map { t -> Any in
                                          var o = try jsonObject(t.row) as? [String: Any] ?? [:]
                                          o["browser"] = t.browser
                                          return o
                                      }]
            if req.args.contains("--debug") {
                out["browsers"] = bridge.browsers.values.sorted { $0.id < $1.id }.map { b -> [String: Any] in
                    ["id": b.id, "bundleID": b.bundleID, "allRouted": allRouted(b),
                     "extensionId": b.hello?.extensionId ?? "", "version": b.hello?.version ?? "",
                     "levels": b.levels.mapValues { ["rms": $0.rms, "peak": $0.peak] }]
                }
                out["metersOn"] = bridge.metersOn
                out["sent"] = bridge.sentLog
            }
            return out
        case "tab":
            // tab set-device <tab> <label> | set-volume <tab> <percent> | activate <tab>
            // <tab> is a tab id, or <browser>:<tabId> when two browsers have that id (see `tabs`).
            let action = try req.arg(0)
            let ref = try req.arg(1).split(separator: ":").map(String.init)
            guard let id = ref.last.flatMap({ Int($0) }) else { throw ControlError("no Chrome tab \(req.args[1])") }
            let browser = ref.count == 2 ? Int(ref[0]) : nil
            let hits = bridge.tabs.filter { $0.row.tabId == id && (browser == nil || $0.browser == browser) }
            guard let hit = hits.first else { throw ControlError("no Chrome tab \(req.args[1])") }
            guard hits.count == 1 else {
                throw ControlError("tab \(id) is open in \(hits.count) browsers; use \(hits.map { "\($0.browser):\(id)" }.joined(separator: " or "))")
            }
            switch action {
            case "set-device":
                let label = req.args.count > 2 ? req.args[2] : ""
                // A captured tab changes its capture output; any other tab saves the site's device.
                let type = hit.row.mode == "captured" ? "setForceDevice" : "setSiteDevice"
                return try bridge.requestSync(hit.browser, ["type": type, "tabId": id, "label": label]) ?? NSNull()
            case "set-volume":
                guard let p = Int(try req.arg(2)) else { throw ControlError("percent must be a whole number") }
                return try bridge.requestSync(hit.browser, ["type": "setVolume", "tabId": id, "percent": p]) ?? NSNull()
            case "activate":
                return try bridge.requestSync(hit.browser, ["type": "activateTab", "tabId": id]) ?? NSNull()
            default: throw ControlError("tab set-device|set-volume|activate")
            }
        case "meters":
            bridge.setMeters(try req.arg(0) == "on")
            return "meters \(bridge.metersOn ? "on" : "off")"
        case "browsers":
            // `browsers` lists guarded browsers; `browsers route-all <bundleID> on|off` opts one in or out.
            if req.args.first == "route-all" {
                let id = try req.arg(1), flag = try req.arg(2)
                guard flag == "on" || flag == "off" else { throw ControlError("route-all takes on or off") }
                try setRouteAll(id, flag == "on")
            }
            return ["guarded": ChromeGuard.browsers.keys.sorted(), "routeAll": settings.routeAllBrowsers]
        case "rules":
            return try jsonObject(manager.store.rules.values.sorted { $0.bundleID < $1.bundleID })
        case "levels":
            return manager.routes.mapValues { r -> [String: Any] in
                ["rms": Double(r.level.rms), "peak": Double(r.level.peak), "percent": r.percent, "deviceUID": r.deviceUID,
                 "debug": (r as? AppRouter)?.debug ?? [:]]
            }
        case "aggregates":
            return DeviceMonitor.scan(includeOurs: true).filter { $0.uid.hasPrefix(aggregateUIDPrefix) }.map(\.name)
        case "settings":
            // settings open [pane] | settings state | settings close
            switch req.args.first ?? "state" {
            case "open":
                let pane = req.args.count > 1 ? SettingsState.Pane(rawValue: req.args[1]) : nil
                if req.args.count > 1 && pane == nil { throw ControlError("panes: apps devices chrome general about") }
                openSettings(pane)
                return ["open": settingsWindow.isOpen, "pane": settingsWindow.state.pane.rawValue,
                        "title": NSApp.windows.first { $0.isVisible && $0.title.contains("Settings") }?.title ?? ""]
            case "close":
                NSApp.windows.first { $0.title.contains("Settings") }?.close()
                return ["open": settingsWindow.isOpen]
            default:
                settingsWindow.rebuild()
                return try jsonObject(settingsWindow.state)
            }
        case "test-tone":
            // Same as Settings → Devices → Test. Tests use BlackHole so nothing is heard.
            let d = try resolveDevice(try req.arg(0))
            try settingsWindow.testTone(d.uid)
            return "tone on \(d.name)"
        case "panel":
            // panel open | close | state. Tries a click on the real menu bar item; SwiftUI's MenuBarExtra
            // ignores synthetic clicks, so it then drives the same setVisible the window observer calls.
            let action = req.args.first ?? "state"
            guard ["open", "close", "state"].contains(action) else { throw ControlError("panel open|close|state") }
            var via = "none"
            if action != "state" && (action == "open") != panel.visible {
                if let button = statusButton() { click(button) }
                let end = Date().addingTimeInterval(0.5)
                while panel.visible != (action == "open") && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                via = panel.visible == (action == "open") ? "click" : "direct"
                if via == "direct" { panel.setVisible(action == "open") }
            }
            return ["visible": panel.visible, "metersOn": bridge.metersOn, "via": via]
        case "ui-state":
            // The menu bar panel's view model, as the panel shows it right now.
            processes.refresh()
            panel.rebuild()
            return try jsonObject(panel.state)
        case "state":
            processes.refresh()
            let appRows: [[String: Any]] = processes.apps.map { app in
                let rule = manager.store.rules[app.bundleID]
                return ["bundleID": app.bundleID, "name": app.name, "playing": app.playing,
                        "route": manager.status(app.bundleID).rawValue,
                        "deviceUID": rule?.deviceUID ?? "", "percent": rule?.percent ?? Volume.defaultPercent]
            }
            let ruleRows: [[String: Any]] = manager.store.rules.values.sorted { $0.bundleID < $1.bundleID }.map {
                ["bundleID": $0.bundleID, "deviceUID": $0.deviceUID, "deviceName": $0.deviceName, "percent": $0.percent,
                 "route": manager.status($0.bundleID).rawValue, "error": manager.errors[$0.bundleID] ?? ""]
            }
            return ["version": appVersion, "pid": Int(ProcessInfo.processInfo.processIdentifier), "apps": appRows, "rules": ruleRows]
        default: throw ControlError("unknown command: \(req.cmd)")
        }
    }
}

@main
struct OpenAudioRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Open Audio Router", systemImage: "speaker.wave.2") {
            PanelHost(model: delegate.panel)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Encodes a Codable value into JSONSerialization-friendly objects for control replies.
func jsonObject<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}
