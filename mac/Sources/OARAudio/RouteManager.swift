import CoreAudio
import Foundation
import OARCore

public enum RouteStatus: String, Codable, Sendable {
    case none           // no rule
    case waiting        // rule saved, app not playing
    case active         // routed now
    case deviceMissing  // rule's device isn't connected; app plays on the system default
    case guarded        // a browser with per-tab control; native routing is off for it
    case failed         // Core Audio refused (see `errors`)
}

/// Keeps live routes in line with saved rules, running apps and connected devices.
public final class RouteManager {
    public let store: RuleStore
    let devices: DeviceMonitor
    let processes: ProcessMonitor
    public private(set) var routes: [String: AppRouter] = [:]
    public private(set) var errors: [String: String] = [:]
    /// Called after every reconcile that changed something (main queue).
    public var onChange: (() -> Void)?
    /// Whether an app may be routed natively (16.3's browser guard plugs in here).
    public var mayRoute: (String) -> Bool = { _ in true }

    public init(store: RuleStore, devices: DeviceMonitor, processes: ProcessMonitor) {
        self.store = store
        self.devices = devices
        self.processes = processes
    }

    public func status(_ bundleID: String) -> RouteStatus {
        guard let rule = store.rules[bundleID] else { return .none }
        if !mayRoute(bundleID) { return .guarded }
        if routes[bundleID] != nil { return .active }
        if devices.device(uid: rule.deviceUID) == nil { return .deviceMissing }
        if errors[bundleID] != nil { return .failed }
        return .waiting
    }

    public func setRule(_ rule: AppRule) throws {
        try store.set(rule)
        errors[rule.bundleID] = nil
        reconcile()
    }

    public func deleteRule(_ bundleID: String) throws {
        try store.delete(bundleID)
        errors[bundleID] = nil
        reconcile()
    }

    public func stopAll() {
        routes.values.forEach { $0.stop() }
        routes = [:]
    }

    /// Route every playing app that has a rule and a connected device; tear down the rest.
    public func reconcile() {
        var changed = false
        for (bundle, router) in routes {
            let rule = store.rules[bundle]
            let app = processes.app(bundle)
            if rule == nil || app == nil || !mayRoute(bundle) || devices.device(uid: rule!.deviceUID) == nil {
                router.stop()
                routes[bundle] = nil
                changed = true
            }
        }
        for (bundle, rule) in store.rules {
            guard mayRoute(bundle), let app = processes.app(bundle), devices.device(uid: rule.deviceUID) != nil else { continue }
            do {
                if let r = routes[bundle] {
                    if r.deviceUID != rule.deviceUID { try r.setDevice(rule.deviceUID); changed = true }
                    if Set(r.processObjectIDs) != Set(app.processObjectIDs) { try r.setProcesses(app.processObjectIDs); changed = true }
                    if r.percent != rule.percent { r.setGain(rule.percent); changed = true }
                } else if app.playing, errors[bundle] == nil {
                    // A route stays up while the app is paused; it starts on the first sound.
                    routes[bundle] = try AppRouter(bundleID: bundle, processObjectIDs: app.processObjectIDs,
                                                   deviceUID: rule.deviceUID, percent: rule.percent)
                    changed = true
                }
            } catch {
                routes.removeValue(forKey: bundle)?.stop()
                errors[bundle] = "\(error)" // not retried until the rule changes
                changed = true
            }
        }
        if changed { onChange?() }
    }
}
