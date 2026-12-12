import Foundation

/// Everything the Settings window shows; decoded from mac/Fixtures/settings-*.json for snapshots.
public struct SettingsState: Codable, Equatable {
    public enum Pane: String, Codable, CaseIterable, Identifiable {
        case apps, devices, chrome, general, about
        public var id: String { rawValue }
        public var title: String { ["apps": "Apps", "devices": "Devices", "chrome": "Chrome", "general": "General", "about": "About"][rawValue]! }
        public var symbol: String {
            ["apps": "square.grid.2x2", "devices": "hifispeaker.2", "chrome": "puzzlepiece.extension", "general": "gearshape", "about": "info.circle"][rawValue]!
        }
    }

    public struct Rule: Codable, Equatable, Identifiable {
        public var bundleID: String
        public var name: String
        public var deviceUID: String   // "" = system default
        public var deviceName: String
        public var connected: Bool
        public var percent: Int
        public var id: String { bundleID }
        public init(bundleID: String, name: String, deviceUID: String, deviceName: String, connected: Bool, percent: Int) {
            self.bundleID = bundleID; self.name = name; self.deviceUID = deviceUID; self.deviceName = deviceName
            self.connected = connected; self.percent = percent
        }
    }

    public struct Device: Codable, Equatable, Identifiable {
        public var uid: String
        public var name: String
        public var transport: String
        public var isDefault: Bool
        public var id: String { uid }
        public init(uid: String, name: String, transport: String, isDefault: Bool) {
            self.uid = uid; self.name = name; self.transport = transport; self.isDefault = isDefault
        }
    }

    public struct Browser: Codable, Equatable, Identifiable {
        public var bundleID: String
        public var name: String
        public var state: String       // notInstalled | installed | outdated
        public var connected: Bool     // its extension is talking to the app now
        public var routeAll: Bool
        public var id: String { bundleID }
        public init(bundleID: String, name: String, state: String, connected: Bool, routeAll: Bool) {
            self.bundleID = bundleID; self.name = name; self.state = state; self.connected = connected; self.routeAll = routeAll
        }
    }

    public var pane: Pane
    public var rules: [Rule]
    public var undoName: String?       // "Undo Forget Spotify" when set
    public var devices: [Device]
    public var testingUID: String?     // device whose tone is playing
    public var extensionID: String
    public var hostPath: String
    public var browsers: [Browser]
    public var openAtLogin: Bool
    public var loginNeedsApproval: Bool
    public var showMeters: Bool
    public var version: String
    public var message: String?

    public init(pane: Pane = .apps, rules: [Rule] = [], undoName: String? = nil, devices: [Device] = [], testingUID: String? = nil,
                extensionID: String = "", hostPath: String = "", browsers: [Browser] = [], openAtLogin: Bool = false,
                loginNeedsApproval: Bool = false, showMeters: Bool = true, version: String = "", message: String? = nil) {
        self.pane = pane; self.rules = rules; self.undoName = undoName; self.devices = devices; self.testingUID = testingUID
        self.extensionID = extensionID; self.hostPath = hostPath; self.browsers = browsers; self.openAtLogin = openAtLogin
        self.loginNeedsApproval = loginNeedsApproval; self.showMeters = showMeters; self.version = version; self.message = message
    }
}

public struct SettingsActions {
    public var selectPane: (SettingsState.Pane) -> Void = { _ in }
    public var setRuleDevice: (String, String) -> Void = { _, _ in }   // bundleID, uid ("" = system default)
    public var forget: (String) -> Void = { _ in }
    public var undo: () -> Void = {}
    public var testDevice: (String) -> Void = { _ in }
    public var installChrome: () -> Void = {}
    public var setRouteAll: (String, Bool) -> Void = { _, _ in }
    public var setOpenAtLogin: (Bool) -> Void = { _ in }
    public var setShowMeters: (Bool) -> Void = { _ in }
    public var openURL: (URL) -> Void = { _ in }
    public init() {}
}
