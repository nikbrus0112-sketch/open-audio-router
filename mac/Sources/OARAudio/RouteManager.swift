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

/// What RouteManager needs from its inputs; the monitors and AppRouter provide them,
/// and tests substitute fakes (no Core Audio).
/// `device(uid: "")` is the current system default output (a rule that follows it).
public protocol DeviceLookup: AnyObject { func device(uid: String) -> AudioDevice? }
public protocol AppLookup: AnyObject { func app(_ bundleID: String) -> AudioApp? }
public protocol Route: AnyObject {
    var deviceUID: String { get }
    var processObjectIDs: [AudioObjectID] { get }
    var percent: Int { get }
    var level: (rms: Float, peak: Float) { get }
    func setDevice(_ uid: String) throws
    func setProcesses(_ ids: [AudioObjectID]) throws
    func setGain(_ percent: Int)
    func stop()
}
extension DeviceMonitor: DeviceLookup {}
extension RouteManager: RuleEditing { public var savedRules: [String: AppRule] { store.rules } }
extension ProcessMonitor: AppLookup {}
extension AppRouter: Route {}

/// Keeps live routes in line with saved rules, running apps and connected devices.
public final class RouteManager {
    public typealias Factory = (_ bundleID: String, _ ids: [AudioObjectID], _ deviceUID: String, _ percent: Int) throws -> Route
    public let store: RuleStore
    let devices: DeviceLookup
    let processes: AppLookup
    let makeRoute: Factory
    public private(set) var routes: [String: Route] = [:]
    public private(set) var errors: [String: String] = [:]
    /// The device a failed route was aimed at; a different target (default output moved) retries.
    var errorTargets: [String: String] = [:]
    /// Called after every reconcile that changed something (main queue).
    public var onChange: (() -> Void)?
    /// Browsers the user opted into native routing ("Route all of Chrome").
    public var routeAllBrowsers: Set<String> = [] { didSet { reconcile() } }

    public init(store: RuleStore, devices: DeviceLookup, processes: AppLookup,
                makeRoute: @escaping Factory = { try AppRouter(bundleID: $0, processObjectIDs: $1, deviceUID: $2, percent: $3) }) {
        self.store = store
        self.devices = devices
        self.processes = processes
        self.makeRoute = makeRoute
    }

    /// Browsers with per-tab control are only routed natively when opted in.
    public func mayRoute(_ bundleID: String) -> Bool { ChromeGuard.mayRoute(bundleID, optedIn: routeAllBrowsers) }

    public func status(_ bundleID: String) -> RouteStatus {
        if !mayRoute(bundleID) { return .guarded }
        guard let rule = store.rules[bundleID] else { return .none }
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
        // A failure is retried once its cause may have changed: the app restarted or the device came and went.
        for bundle in errors.keys where processes.app(bundle) == nil
            || store.rules[bundle].map({ devices.device(uid: $0.deviceUID)?.uid != errorTargets[bundle] }) ?? true {
            errors[bundle] = nil
            errorTargets[bundle] = nil
        }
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
            guard mayRoute(bundle), let app = processes.app(bundle), let target = devices.device(uid: rule.deviceUID)?.uid else { continue }
            do {
                if let r = routes[bundle] {
                    if r.deviceUID != target { try r.setDevice(target); changed = true }
                    if Set(r.processObjectIDs) != Set(app.processObjectIDs) { try r.setProcesses(app.processObjectIDs); changed = true }
                    if r.percent != rule.percent { r.setGain(rule.percent); changed = true }
                } else if app.playing, errors[bundle] == nil {
                    // A route stays up while the app is paused; it starts on the first sound.
                    routes[bundle] = try makeRoute(bundle, app.processObjectIDs, target, rule.percent)
                    changed = true
                }
            } catch {
                routes.removeValue(forKey: bundle)?.stop()
                errors[bundle] = "\(error)" // retried when the rule, the app or the target device changes
                errorTargets[bundle] = target
                changed = true
            }
        }
        if changed { onChange?() }
    }
}
