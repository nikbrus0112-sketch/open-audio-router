import AppKit
import OARAudio
import OARBridge
import OARCore
import OARUI
import SwiftUI

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

final class AppDelegate: NSObject, NSApplicationDelegate {
    let control = ControlServer()
    var devices: DeviceMonitor!
    var processes: ProcessMonitor!
    var routes: [String: AppRouter] = [:]

    func applicationWillFinishLaunching(_ note: Notification) {
        ignoreSIGPIPE()
        // Single instance: a lock file held for the app's lifetime (two launches at once can't both quit).
        if !acquireInstanceLock() { exit(0) }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        devices = DeviceMonitor()
        processes = ProcessMonitor()
        control.handler = { [unowned self] req in try self.command(req) }
        do { try control.start() } catch { NSLog("control socket: \(error)") }
    }

    func applicationWillTerminate(_ note: Notification) {
        routes.values.forEach { $0.stop() }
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
        case "route":
            let bundle = try req.arg(0), dev = try resolveDevice(try req.arg(1))
            let percent = Int(req.args.count > 2 ? req.args[2] : "100") ?? 100
            processes.refresh()
            guard let app = processes.app(bundle) else { throw ControlError("\(bundle) isn't playing audio") }
            if let r = routes[bundle] {
                try r.setProcesses(app.processObjectIDs)
                try r.setDevice(dev.uid)
                r.setGain(percent)
            } else {
                routes[bundle] = try AppRouter(bundleID: bundle, processObjectIDs: app.processObjectIDs, deviceUID: dev.uid, percent: percent)
            }
            return ["bundleID": bundle, "device": dev.name, "percent": routes[bundle]!.percent]
        case "unroute":
            let bundle = try req.arg(0)
            routes.removeValue(forKey: bundle)?.stop()
            return "unrouted \(bundle)"
        case "levels":
            return routes.mapValues { r -> [String: Any] in
                ["rms": Double(r.level.rms), "peak": Double(r.level.peak), "percent": r.percent, "deviceUID": r.deviceUID, "debug": r.debug]
            }
        case "aggregates":
            return DeviceMonitor.scan(includeOurs: true).filter { $0.uid.hasPrefix(aggregateUIDPrefix) }.map(\.name)
        case "state": return ["version": appVersion, "pid": Int(ProcessInfo.processInfo.processIdentifier)]
        default: throw ControlError("unknown command: \(req.cmd)")
        }
    }
}

@main
struct OpenAudioRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Open Audio Router", systemImage: "speaker.wave.2") {
            PlaceholderPanel()
        }
        .menuBarExtraStyle(.window)
    }
}

/// Encodes a Codable value into JSONSerialization-friendly objects for control replies.
func jsonObject<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}
