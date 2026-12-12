import Foundation

/// Where saved rules live and how they change. RouteManager conforms (edits re-route at once);
/// tests use a RuleStore-backed fake.
public protocol RuleEditing: AnyObject {
    var savedRules: [String: AppRule] { get }
    func setRule(_ rule: AppRule) throws
    func deleteRule(_ bundleID: String) throws
}

/// The Settings → Apps pane's logic: edit, forget and undo saved rules.
public final class SettingsModel {
    let rules: RuleEditing
    /// Rules forgotten this session, newest last; Undo restores the newest.
    public private(set) var forgotten: [AppRule] = []

    public init(rules: RuleEditing) { self.rules = rules }

    public var sortedRules: [AppRule] { rules.savedRules.values.sorted { $0.bundleID.lowercased() < $1.bundleID.lowercased() } }
    public var canUndo: Bool { !forgotten.isEmpty }

    public func forget(_ bundleID: String) throws {
        guard let r = rules.savedRules[bundleID] else { return }
        try rules.deleteRule(bundleID)
        forgotten.append(r)
    }

    @discardableResult
    public func undo() throws -> AppRule? {
        guard let r = forgotten.last else { return nil }
        try rules.setRule(r)
        forgotten.removeLast()
        return r
    }

    /// `uid` "" = follow the system default output.
    public func setDevice(_ bundleID: String, uid: String, name: String) throws {
        guard var r = rules.savedRules[bundleID] else { return }
        r.deviceUID = uid
        r.deviceName = name
        try rules.setRule(r)
    }

    public func setPercent(_ bundleID: String, _ percent: Int) throws {
        guard var r = rules.savedRules[bundleID] else { return }
        r.percent = Volume.clamp(Double(percent))
        try rules.setRule(r)
    }
}
