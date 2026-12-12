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
    /// A forgotten rule whose app has a rule again (set since) is stale: undoing it would overwrite that.
    private func dropStale() { forgotten.removeAll { rules.savedRules[$0.bundleID] != nil } }
    public var nextUndo: AppRule? { forgotten.last { rules.savedRules[$0.bundleID] == nil } }
    public var canUndo: Bool { nextUndo != nil }

    public func forget(_ bundleID: String) throws {
        guard let r = rules.savedRules[bundleID] else { return }
        try rules.deleteRule(bundleID)
        forgotten.append(r)
    }

    @discardableResult
    public func undo() throws -> AppRule? {
        dropStale()
        guard let r = forgotten.last else { return nil }
        try rules.setRule(r)
        forgotten.removeLast()
        return r
    }

    /// The one way rules are edited (panel and Settings). `uid` "" = follow the system default;
    /// nil keeps the current device or volume. System default at 100% needs no rule, so it's deleted.
    public func set(_ bundleID: String, uid: String? = nil, percent: Int? = nil, deviceName: String = "") throws {
        let old = rules.savedRules[bundleID]
        let uid = uid ?? old?.deviceUID ?? ""
        let percent = Volume.clamp(Double(percent ?? old?.percent ?? Volume.defaultPercent))
        if uid.isEmpty && percent == Volume.defaultPercent {
            if old != nil { try rules.deleteRule(bundleID) }
            return
        }
        let name = uid.isEmpty ? "" : (deviceName.isEmpty && uid == old?.deviceUID ? old?.deviceName ?? "" : deviceName)
        try rules.setRule(AppRule(bundleID: bundleID, deviceUID: uid, deviceName: name, percent: percent))
    }
}
