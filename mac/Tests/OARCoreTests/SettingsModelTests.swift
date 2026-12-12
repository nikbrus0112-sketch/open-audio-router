import Foundation
import Testing
@testable import OARCore

final class StoreRules: RuleEditing {
    let store: RuleStore
    init(_ store: RuleStore) { self.store = store }
    var savedRules: [String: AppRule] { store.rules }
    func setRule(_ r: AppRule) throws { try store.set(r) }
    func deleteRule(_ id: String) throws { try store.delete(id) }
}

let installScript = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("scripts/install.sh")

func sh(_ args: [String]) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = args
    let out = Pipe(); p.standardOutput = out
    try p.run(); p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

@Suite struct SettingsModelTests {
    @Test func settingsModelForgetUndoAndEditsPersist() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oar-settings-\(UUID()).json")
        let m = SettingsModel(rules: StoreRules(RuleStore(url: url)))
        let rules = m.rules as! StoreRules
        try rules.setRule(AppRule(bundleID: "com.spotify.client", deviceUID: "airpods", deviceName: "AirPods", percent: 150))
        try rules.setRule(AppRule(bundleID: "us.zoom.xos", deviceUID: "spk", deviceName: "Speakers"))
        #expect(m.sortedRules.map(\.bundleID) == ["com.spotify.client", "us.zoom.xos"])

        try m.forget("com.spotify.client")
        #expect(m.canUndo && RuleStore(url: url).rules["com.spotify.client"] == nil)
        let back = try m.undo()
        #expect(back?.percent == 150 && !m.canUndo)
        #expect(RuleStore(url: url).rules["com.spotify.client"] == AppRule(bundleID: "com.spotify.client", deviceUID: "airpods", deviceName: "AirPods", percent: 150))

        try m.setDevice("us.zoom.xos", uid: "", name: "")
        try m.setPercent("us.zoom.xos", 500)
        let z = RuleStore(url: url).rules["us.zoom.xos"]
        #expect(z?.deviceUID == "" && z?.percent == 300)

        // Undo restores the most recently forgotten first.
        try m.forget("us.zoom.xos"); try m.forget("com.spotify.client")
        #expect(try m.undo()?.bundleID == "com.spotify.client")
        #expect(try m.undo()?.bundleID == "us.zoom.xos")
        #expect(try m.undo() == nil)
    }

    @Test(arguments: ["/Users/me/Applications/Open Audio Router.app/Contents/MacOS/oar-native-host", #"/tmp/we"ird\path/host"#])
    func installerManifestMatchesInstallScript(path: String) throws {
        #expect(try sh([installScript.path, "--print-manifest", path]) == ChromeInstaller.manifest(hostPath: path))
    }

    @Test func installerBrowserListMatchesInstallScript() throws {
        let script = try String(contentsOf: installScript, encoding: .utf8)
        let block = script.components(separatedBy: "BROWSERS=\"")[1].components(separatedBy: "\"")[0]
        #expect(block.split(separator: "\n").map(String.init) == ChromeInstaller.browsers.map(\.folder))
    }

    @Test func installerWritesManifestsForFoundBrowsers() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("oar-home-\(UUID())")
        let support = home.appendingPathComponent("Library/Application Support")
        for f in ["Google/Chrome", "Microsoft Edge"] {
            try FileManager.default.createDirectory(at: support.appendingPathComponent(f), withIntermediateDirectories: true)
        }
        let host = "/Applications/X.app/Contents/MacOS/oar-native-host"
        #expect(ChromeInstaller.scan(home: home, hostPath: host).map(\.state) == [.notInstalled, .notInstalled])
        let written = try ChromeInstaller.install(home: home, hostPath: host)
        #expect(written.count == 2)
        for u in written { #expect(try String(contentsOf: u, encoding: .utf8) == sh([installScript.path, "--print-manifest", host])) }
        #expect(ChromeInstaller.scan(home: home, hostPath: host).map(\.state) == [.installed, .installed])
        #expect(ChromeInstaller.scan(home: home, hostPath: "/elsewhere").map(\.state) == [.outdated, .outdated])
        let list = try String(contentsOf: support.appendingPathComponent("OpenAudioRouter/installed-files.txt"), encoding: .utf8)
        #expect(list.split(separator: "\n").count == 2)
    }
}
