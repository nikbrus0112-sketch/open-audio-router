import Foundation

/// Everything the menu bar panel shows. Built by the app from live state, or decoded
/// from mac/Fixtures/panel-*.json for snapshots; `oarctl ui-state` prints it.
public struct PanelState: Codable, Equatable {
    public struct Output: Codable, Equatable, Identifiable {
        public var uid: String
        public var name: String
        public var id: String { uid }
        public init(uid: String, name: String) { self.uid = uid; self.name = name }
    }

    public struct ChromeTab: Codable, Equatable, Identifiable {
        public var browser: Int = 0  // bridge connection; tab ids are only unique per browser
        public var tabId: Int
        public var title: String
        public var host: String?
        public var mode: String      // default | remembered | captured | unroutable
        public var label: String     // "" = system default
        public var missing: Bool
        public var percent: Int
        public var canBoost: Bool
        public var audible: Bool
        public var isActive: Bool
        public var level: Double?    // 0...1 meter bar for captured tabs
        public var id: String { "\(browser):\(tabId)" }
        enum CodingKeys: String, CodingKey { case browser, tabId, title, host, mode, label, missing, percent, canBoost, audible, isActive, level }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            browser = try c.decodeIfPresent(Int.self, forKey: .browser) ?? 0
            tabId = try c.decode(Int.self, forKey: .tabId); title = try c.decode(String.self, forKey: .title)
            host = try c.decodeIfPresent(String.self, forKey: .host); mode = try c.decode(String.self, forKey: .mode)
            label = try c.decode(String.self, forKey: .label); missing = try c.decodeIfPresent(Bool.self, forKey: .missing) ?? false
            percent = try c.decodeIfPresent(Int.self, forKey: .percent) ?? 100
            canBoost = try c.decodeIfPresent(Bool.self, forKey: .canBoost) ?? false
            audible = try c.decodeIfPresent(Bool.self, forKey: .audible) ?? false
            isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
            level = try c.decodeIfPresent(Double.self, forKey: .level)
        }
        public init(browser: Int = 0, tabId: Int, title: String, host: String?, mode: String, label: String, missing: Bool = false,
                    percent: Int = 100, canBoost: Bool = false, audible: Bool = false, isActive: Bool = false, level: Double? = nil) {
            self.browser = browser; self.tabId = tabId; self.title = title; self.host = host; self.mode = mode; self.label = label; self.missing = missing
            self.percent = percent; self.canBoost = canBoost; self.audible = audible; self.isActive = isActive; self.level = level
        }
    }

    public struct App: Codable, Equatable, Identifiable {
        public var bundleID: String
        public var name: String
        public var playing: Bool
        public var route: String      // RouteStatus raw value
        public var deviceUID: String  // "" = system default
        public var deviceName: String
        public var percent: Int
        public var level: Double?     // 0...1 meter bar while routed
        public var id: String { bundleID }
        public var guarded: Bool { route == "guarded" }
        public init(bundleID: String, name: String, playing: Bool, route: String, deviceUID: String = "",
                    deviceName: String = "", percent: Int = 100, level: Double? = nil) {
            self.bundleID = bundleID; self.name = name; self.playing = playing; self.route = route
            self.deviceUID = deviceUID; self.deviceName = deviceName; self.percent = percent; self.level = level
        }
    }

    public var outputs: [Output]
    public var systemOutputUID: String
    public var chromeConnected: Bool
    public var chromeDevices: [String]
    public var chromeTabs: [ChromeTab]
    public var apps: [App]
    public var showMeters: Bool
    public var message: String?

    public init(outputs: [Output] = [], systemOutputUID: String = "", chromeConnected: Bool = false, chromeDevices: [String] = [],
                chromeTabs: [ChromeTab] = [], apps: [App] = [], showMeters: Bool = true, message: String? = nil) {
        self.outputs = outputs; self.systemOutputUID = systemOutputUID; self.chromeConnected = chromeConnected
        self.chromeDevices = chromeDevices; self.chromeTabs = chromeTabs; self.apps = apps; self.showMeters = showMeters; self.message = message
    }
}

/// What the panel's controls do. The app wires these to the monitors, RouteManager and bridge.
public struct PanelActions {
    public var setSystemOutput: (String) -> Void = { _ in }
    public var setTabDevice: (PanelState.ChromeTab, String) -> Void = { _, _ in }
    public var setTabVolume: (PanelState.ChromeTab, Int) -> Void = { _, _ in }
    public var openTab: (PanelState.ChromeTab) -> Void = { _ in }
    public var setAppDevice: (String, String) -> Void = { _, _ in }   // "" = system default
    public var setAppVolume: (String, Int) -> Void = { _, _ in }
    public var routeAllBrowser: (String, Bool) -> Void = { _, _ in }
    public var installChrome: () -> Void = {}
    public var openSettings: () -> Void = {}
    public var quit: () -> Void = {}
    public init() {}
}
