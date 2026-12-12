import Foundation

/// Browsers whose tabs the Chrome extension routes one by one. A process tap on one of
/// them captures all of its tabs and would undo the extension's per-tab choices, so they
/// aren't routed natively unless the user opts in ("Route all of <browser>").
public enum ChromeGuard {
    public static let browsers: [String: String] = [
        "com.google.chrome": "Google Chrome",
        "com.google.chrome.beta": "Google Chrome Beta",
        "com.google.chrome.dev": "Google Chrome Dev",
        "com.google.chrome.canary": "Google Chrome Canary",
        "com.google.chrome.for.testing": "Google Chrome for Testing",
        "org.chromium.chromium": "Chromium",
        "com.brave.browser": "Brave Browser",
        "com.microsoft.edgemac": "Microsoft Edge",
        "company.thebrowser.browser": "Arc",
        "com.vivaldi.vivaldi": "Vivaldi",
        "com.operasoftware.opera": "Opera",
        "com.operasoftware.operagx": "Opera GX",
    ]

    /// Each family's beta/dev/canary/nightly builds extend the main bundle ID with a dot.
    public static func isGuardedBrowser(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return browsers.keys.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    public static func mayRoute(_ bundleID: String, optedIn: Set<String>) -> Bool {
        !isGuardedBrowser(bundleID) || optedIn.contains { $0.lowercased() == bundleID.lowercased() }
    }
}

/// App-wide preferences, stored next to the rules.
public struct AppSettings: Codable, Equatable, Sendable {
    public var routeAllBrowsers: [String] = [] // browsers the user opted into native routing
    public var showMeters = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routeAllBrowsers = try c.decodeIfPresent([String].self, forKey: .routeAllBrowsers) ?? []
        showMeters = try c.decodeIfPresent(Bool.self, forKey: .showMeters) ?? true
    }

    public static var defaultURL: URL {
        RuleStore.defaultURL.deletingLastPathComponent().appendingPathComponent("settings.json")
    }

    /// Missing file → defaults. An unreadable or corrupt file is moved aside first, so a
    /// later save can't destroy the user's settings without a backup.
    public static func load(_ url: URL = defaultURL) -> AppSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppSettings() }
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(AppSettings.self, from: d) { return s }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))"))
        return AppSettings()
    }

    public func save(_ url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
