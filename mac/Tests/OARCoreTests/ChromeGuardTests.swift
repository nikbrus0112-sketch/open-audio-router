import Foundation
import Testing
@testable import OARCore

@Test(arguments: ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.google.chrome.for.testing",
                  "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "org.chromium.Chromium",
                  "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Canary", "com.brave.Browser.nightly", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"])
func browsersAreGuarded(_ id: String) {
    #expect(ChromeGuard.isGuardedBrowser(id))
    #expect(!ChromeGuard.mayRoute(id, optedIn: []))
    #expect(ChromeGuard.mayRoute(id, optedIn: [id]))
}

@Test(arguments: ["com.spotify.client", "com.apple.Safari", "com.apple.Music", "us.zoom.xos", "oar-tone", "afplay", "com.google.Chromecast"])
func othersAreNot(_ id: String) {
    #expect(!ChromeGuard.isGuardedBrowser(id))
    #expect(ChromeGuard.mayRoute(id, optedIn: []))
}

@Test func optInMatchesIgnoringCase() {
    #expect(ChromeGuard.mayRoute("com.google.Chrome", optedIn: ["com.google.chrome"]))
    #expect(!ChromeGuard.mayRoute("com.google.Chrome", optedIn: ["com.brave.Browser"]))
}

@Test func settingsRoundTripAndTolerance() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("oar-settings-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(AppSettings.load(url) == AppSettings())
    var s = AppSettings(); s.routeAllBrowsers = ["com.google.Chrome"]; s.showMeters = false
    try s.save(url)
    #expect(AppSettings.load(url) == s)
    try Data("{not json".utf8).write(to: url)
    #expect(AppSettings.load(url) == AppSettings()) // corrupt → defaults, file moved aside
    #expect(!FileManager.default.fileExists(atPath: url.path))
    try Data(#"{"showMeters":false}"#.utf8).write(to: url)
    #expect(AppSettings.load(url).showMeters == false && AppSettings.load(url).routeAllBrowsers.isEmpty)
}
