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
}

/// Rules as JSON on disk, written atomically. A corrupt file is moved aside, not lost.
public final class RuleStore {
    public let url: URL
    public private(set) var rules: [String: AppRule] = [:]

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenAudioRouter/rules.json")
    }

    public init(url: URL = RuleStore.defaultURL) {
        self.url = url
        load()
    }

    public func load() {
        guard let data = try? Data(contentsOf: url) else { rules = [:]; return }
        do {
            let list = try JSONDecoder().decode([AppRule].self, from: data)
            rules = Dictionary(list.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, b in b })
        } catch {
            let aside = url.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            rules = [:]
        }
    }

    public func set(_ rule: AppRule) throws { rules[rule.bundleID] = rule; try save() }
    public func delete(_ bundleID: String) throws { rules[bundleID] = nil; try save() }

    func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(rules.values.sorted { $0.bundleID < $1.bundleID }).write(to: url, options: .atomic)
    }
}
