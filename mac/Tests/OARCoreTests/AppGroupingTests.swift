import Testing
@testable import OARCore

let running = [
    "com.google.Chrome": "Google Chrome",
    "com.microsoft.edgemac": "Microsoft Edge",
    "com.brave.Browser": "Brave Browser",
    "company.thebrowser.Browser": "Arc",
    "com.apple.Safari": "Safari",
    "com.hnc.Discord": "Discord",
    "com.tinyspeck.slackmacgap": "Slack",
    "com.spotify.client": "Spotify",
    "com.helperbird.App": "Helperbird",
    "com.google.Chrome.helper": "Google Chrome Helper (Aperitif)", // helpers show up as running apps too
]

func proc(_ id: UInt32, _ bundle: String, exe: String = "x", parent: String = "", playing: Bool = false) -> AudioProcessInfo {
    AudioProcessInfo(objectID: id, pid: Int32(id), bundleID: bundle, executable: exe, parentBundleID: parent, playing: playing)
}

@Test(arguments: [
    ("com.google.Chrome.helper", "com.google.Chrome"),
    ("com.google.Chrome.helper.renderer", "com.google.Chrome"),
    ("com.google.Chrome", "com.google.Chrome"),
    ("com.microsoft.edgemac.helper", "com.microsoft.edgemac"),
    ("com.brave.Browser.helper.renderer", "com.brave.Browser"),
    ("company.thebrowser.browser.helper", "company.thebrowser.Browser"), // Arc's helper is lowercase
    ("com.apple.WebKit.WebContent", "com.apple.Safari"),
    ("com.apple.WebKit.GPU", "com.apple.Safari"),
    ("com.hnc.Discord.helper.Renderer", "com.hnc.Discord"),
    ("com.tinyspeck.slackmacgap.helper", "com.tinyspeck.slackmacgap"),
    ("com.spotify.client.helper", "com.spotify.client"),
    ("com.google.Chromecast.thing", "com.google.Chromecast.thing"), // prefix needs a dot boundary
    ("com.helperbird.App", "com.helperbird.App"), // "helper" only counts as a whole component
])
func groupKey(bundle: String, expected: String) {
    #expect(AppGrouping.key(for: proc(1, bundle), runningApps: running) == expected)
}

@Test func helperOfAppNotRunning() {
    #expect(AppGrouping.key(for: proc(1, "com.vendor.App.helper.GPU"), runningApps: [:]) == "com.vendor.App")
}

@Test func toolsWithoutBundle() {
    #expect(AppGrouping.key(for: proc(1, "", exe: "afplay"), runningApps: running) == "afplay")
    #expect(AppGrouping.key(for: proc(1, "", exe: "node", parent: "com.tinyspeck.slackmacgap"), runningApps: running) == "com.tinyspeck.slackmacgap")
}

@Test func groupsMergeAndPlay() {
    let apps = AppGrouping.group([
        proc(10, "com.google.Chrome"),
        proc(11, "com.google.Chrome.helper", playing: true),
        proc(12, "", exe: "afplay", playing: true),
        proc(13, "com.google.Chrome.helper.renderer"),
    ], runningApps: running)
    #expect(apps.map(\.bundleID) == ["com.google.Chrome", "afplay"])
    #expect(apps[0].name == "Google Chrome")
    #expect(apps[0].processObjectIDs == [10, 11, 13])
    #expect(apps[0].playing)
    #expect(apps[1].name == "afplay" && apps[1].playing)
}
