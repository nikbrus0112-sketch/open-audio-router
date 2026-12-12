import Foundation

/// Settings → Chrome's Install/Repair: the same native messaging host manifests that
/// mac/scripts/install.sh writes, byte for byte (a test diffs the two).
public enum ChromeInstaller {
    public static let hostName = "com.openaudiorouter.bridge"
    public static let extensionID = "dfjogmehimmddiedhjdmpeapcabippbg"

    public struct Browser: Equatable, Sendable {
        public let folder: String     // under ~/Library/Application Support
        public let name: String
        public let bundleID: String
    }

    /// Where an installed copy may live. Install/Repair refuses other locations: a dev build
    /// or an app run from Downloads (App Translocation gives it a random path that vanishes).
    public static func isInstalledLocation(_ bundlePath: String, home: String) -> Bool {
        !bundlePath.contains("/AppTranslocation/")
            && (bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix(home + "/Applications/"))
    }

    /// Same order and folders as install.sh's BROWSERS list.
    public static let browsers: [Browser] = [
        .init(folder: "Google/Chrome", name: "Google Chrome", bundleID: "com.google.Chrome"),
        .init(folder: "Google/Chrome Beta", name: "Google Chrome Beta", bundleID: "com.google.Chrome.beta"),
        .init(folder: "Google/Chrome Dev", name: "Google Chrome Dev", bundleID: "com.google.Chrome.dev"),
        .init(folder: "Google/Chrome Canary", name: "Google Chrome Canary", bundleID: "com.google.Chrome.canary"),
        .init(folder: "Google/Chrome for Testing", name: "Google Chrome for Testing", bundleID: "com.google.chrome.for.testing"),
        .init(folder: "Chromium", name: "Chromium", bundleID: "org.chromium.Chromium"),
        .init(folder: "BraveSoftware/Brave-Browser", name: "Brave Browser", bundleID: "com.brave.Browser"),
        .init(folder: "BraveSoftware/Brave-Browser-Beta", name: "Brave Browser Beta", bundleID: "com.brave.Browser.beta"),
        .init(folder: "BraveSoftware/Brave-Browser-Nightly", name: "Brave Browser Nightly", bundleID: "com.brave.Browser.nightly"),
        .init(folder: "Microsoft Edge", name: "Microsoft Edge", bundleID: "com.microsoft.edgemac"),
        .init(folder: "Microsoft Edge Beta", name: "Microsoft Edge Beta", bundleID: "com.microsoft.edgemac.Beta"),
        .init(folder: "Microsoft Edge Dev", name: "Microsoft Edge Dev", bundleID: "com.microsoft.edgemac.Dev"),
        .init(folder: "Microsoft Edge Canary", name: "Microsoft Edge Canary", bundleID: "com.microsoft.edgemac.Canary"),
        .init(folder: "Vivaldi", name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi"),
    ]

    public static func manifest(hostPath: String) -> String {
        let p = hostPath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "{\n  \"name\": \"\(hostName)\",\n  \"description\": \"Open Audio Router Mac app bridge\",\n  \"path\": \"\(p)\",\n  \"type\": \"stdio\",\n  \"allowed_origins\": [\"chrome-extension://\(extensionID)/\"]\n}\n"
    }

    public static func manifestURL(_ b: Browser, home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support").appendingPathComponent(b.folder)
            .appendingPathComponent("NativeMessagingHosts/\(hostName).json")
    }

    public enum State: String, Codable, Sendable { case notInstalled, installed, outdated }

    public struct Found: Equatable, Sendable {
        public let browser: Browser
        public let state: State
    }

    /// Browsers whose profile folder exists, with whether our manifest is there and current.
    public static func scan(home: URL, hostPath: String) -> [Found] {
        let fm = FileManager.default
        let want = manifest(hostPath: hostPath)
        return browsers.compactMap { b in
            let dir = home.appendingPathComponent("Library/Application Support").appendingPathComponent(b.folder)
            guard fm.fileExists(atPath: dir.path) else { return nil }
            guard let have = try? String(contentsOf: manifestURL(b, home: home), encoding: .utf8) else { return Found(browser: b, state: .notInstalled) }
            return Found(browser: b, state: have == want ? .installed : .outdated)
        }
    }

    public struct InstallResult: Sendable {
        public var written: [URL] = []
        public var failed: [(browser: String, error: String)] = []
    }

    /// Writes the manifest into every browser folder found and records the files in
    /// installed-files.txt (so install.sh --uninstall removes them). Like install.sh, a folder
    /// that can't be written is skipped and the rest still installed; the list is always written.
    @discardableResult
    public static func install(home: URL, hostPath: String) throws -> InstallResult {
        var r = InstallResult()
        for f in scan(home: home, hostPath: hostPath) {
            let url = manifestURL(f.browser, home: home)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(manifest(hostPath: hostPath).utf8).write(to: url, options: .atomic)
                r.written.append(url)
            } catch {
                r.failed.append((f.browser.name, error.localizedDescription))
            }
        }
        let written = r.written
        let list = home.appendingPathComponent("Library/Application Support/OpenAudioRouter/installed-files.txt")
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = ((try? String(contentsOf: list, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        let lines = Set(old + written.map(\.path)).sorted()
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: list, options: .atomic)
        return r
    }
}
