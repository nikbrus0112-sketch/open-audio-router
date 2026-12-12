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
    ]

    public static func isGuardedBrowser(_ bundleID: String) -> Bool { browsers[bundleID.lowercased()] != nil }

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

    public static func load(_ url: URL = defaultURL) -> AppSettings {
        (try? JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))) ?? AppSettings()
    }

    public func save(_ url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
