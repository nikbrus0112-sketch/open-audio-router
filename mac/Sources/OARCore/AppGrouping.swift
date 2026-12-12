import Foundation

/// One Core Audio process object, as the grouping rules see it.
public struct AudioProcessInfo: Equatable, Sendable {
    public var objectID: UInt32
    public var pid: Int32
    public var bundleID: String      // empty for command-line tools
    public var executable: String    // e.g. "afplay"
    public var parentBundleID: String // bundle ID of the parent process's app, if any
    public var playing: Bool
    public init(objectID: UInt32, pid: Int32, bundleID: String, executable: String, parentBundleID: String = "", playing: Bool) {
        self.objectID = objectID; self.pid = pid; self.bundleID = bundleID
        self.executable = executable; self.parentBundleID = parentBundleID; self.playing = playing
    }
}

public struct AudioApp: Codable, Equatable, Sendable {
    public var bundleID: String // the group key; an executable name for tools without a bundle
    public var name: String
    public var pids: [Int32]
    public var processObjectIDs: [UInt32]
    public var playing: Bool
}

/// Groups helper processes under the app people think of ("Google Chrome", not
/// "Google Chrome Helper (Renderer)").
public enum AppGrouping {
    /// Processes whose bundle ID says nothing about the app they work for.
    static let aliases: [String: String] = [
        "com.apple.webkit.webcontent": "com.apple.Safari",
        "com.apple.webkit.gpu": "com.apple.Safari",
        "com.apple.webkit.networking": "com.apple.Safari",
    ]

    /// Index of the first dotted component that is "helper" (any case).
    static func helperIndex(_ bundleID: String) -> Int? {
        bundleID.split(separator: ".").firstIndex { $0.lowercased() == "helper" }
    }

    /// `runningApps`: bundle ID → display name of regular apps currently running.
    public static func key(for p: AudioProcessInfo, runningApps: [String: String]) -> String {
        let lower = p.bundleID.lowercased()
        if let a = aliases[lower] { return a }
        if !lower.isEmpty {
            // Longest running app whose bundle ID is a dotted prefix: com.google.Chrome.helper → com.google.Chrome.
            // Helpers are running applications too; they're never a group's target.
            let match = runningApps.keys
                .filter { helperIndex($0) == nil }
                .filter { lower == $0.lowercased() || lower.hasPrefix($0.lowercased() + ".") }
                .max { $0.count < $1.count }
            if let match { return match }
            // Main app not running (or not a regular app): strip a ".helper…" tail.
            if let i = helperIndex(p.bundleID), i > 0 {
                return p.bundleID.split(separator: ".").prefix(i).joined(separator: ".")
            }
        }
        if !p.parentBundleID.isEmpty { return p.parentBundleID }
        if !p.bundleID.isEmpty { return p.bundleID }
        return p.executable
    }

    public static func group(_ procs: [AudioProcessInfo], runningApps: [String: String]) -> [AudioApp] {
        var order: [String] = []
        var groups: [String: AudioApp] = [:]
        for p in procs {
            let k = key(for: p, runningApps: runningApps)
            if groups[k] == nil {
                order.append(k)
                let name = runningApps[k] ?? (k == p.executable ? p.executable : String(k.split(separator: ".").last ?? Substring(k)))
                groups[k] = AudioApp(bundleID: k, name: name, pids: [], processObjectIDs: [], playing: false)
            }
            if !groups[k]!.pids.contains(p.pid) { groups[k]!.pids.append(p.pid) }
            groups[k]!.processObjectIDs.append(p.objectID)
            groups[k]!.playing = groups[k]!.playing || p.playing
        }
        return order.map { groups[$0]! }
    }
}
