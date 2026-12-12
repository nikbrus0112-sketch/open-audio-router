import Foundation

/// A remembered route: this app's sound goes to this device at this volume.
public struct AppRule: Codable, Equatable, Sendable {
    public var bundleID: String
    public var deviceUID: String
    public var deviceName: String // shown when the device is unplugged
    public var percent: Int

    public init(bundleID: String, deviceUID: String, deviceName: String = "", percent: Int = Volume.defaultPercent) {
        self.bundleID = bundleID
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.percent = Volume.clamp(Double(percent))
    }

    // Tolerant decoding: a missing name or volume isn't a reason to lose the rule.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(bundleID: try c.decode(String.self, forKey: .bundleID),
                  deviceUID: try c.decode(String.self, forKey: .deviceUID),
                  deviceName: try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "",
                  percent: try c.decodeIfPresent(Int.self, forKey: .percent) ?? Volume.defaultPercent)
    }
}

/// Rules as JSON on disk, written atomically. A corrupt file is moved aside, not lost.
public final class RuleStore {
    public let url: URL
    public private(set) var rules: [String: AppRule] = [:]
    /// Set when the file exists but couldn't be read (e.g. permissions): saving would overwrite it.
    public private(set) var readError: Error?

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenAudioRouter/rules.json")
    }

    public init(url: URL = RuleStore.defaultURL) {
        self.url = url
        load()
    }

    public func load() {
        rules = [:]
        readError = nil
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { readError = error; return }
        do {
            // Entries are decoded one by one, so a single bad entry doesn't cost the others.
            let raw = try JSONSerialization.jsonObject(with: data) as? [Any] ?? { throw CocoaError(.fileReadCorruptFile) }()
            let list = raw.compactMap { item -> AppRule? in
                // data(withJSONObject:) raises (uncatchable) on non-container values, so check first.
                guard let dict = item as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
                return try? JSONDecoder().decode(AppRule.self, from: d)
            }
            rules = Dictionary(list.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, b in b })
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            do { try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt-\(stamp)")) }
            catch { readError = error } // couldn't keep a backup: don't overwrite it either
        }
    }

    public func set(_ rule: AppRule) throws { rules[rule.bundleID] = rule; try save() }
    public func delete(_ bundleID: String) throws { rules[bundleID] = nil; try save() }

    func save() throws {
        if let readError { throw readError }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(rules.values.sorted { $0.bundleID < $1.bundleID }).write(to: url, options: .atomic)
    }
}
