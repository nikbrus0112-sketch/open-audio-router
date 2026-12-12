import Foundation

/// Messages between the extension and the app (docs/bridge-protocol.md).

public struct ChromeDevice: Codable, Equatable, Sendable {
    public var deviceId: String?
    public var label: String
}

public struct TabRow: Codable, Equatable, Sendable {
    public var tabId: Int
    public var title: String
    public var host: String?
    public var isActive: Bool
    public var audible: Bool
    public var mode: String      // default | remembered | captured | unroutable
    public var label: String     // "" = system default
    public var missing: Bool
    public var percent: Int
    public var status: String?
    public var canCapture: Bool
    public var canBoost: Bool
}

public struct MixerState: Codable, Equatable, Sendable {
    public var type = "mixer"
    public var activeTabId: Int?
    public var rows: [TabRow]
    public var devices: [ChromeDevice]
    public var allRouted: Bool?
    public init(activeTabId: Int?, rows: [TabRow], devices: [ChromeDevice], allRouted: Bool? = nil) {
        self.activeTabId = activeTabId; self.rows = rows; self.devices = devices; self.allRouted = allRouted
    }

    /// Rows and devices decode one by one: a malformed row (page-supplied status, say) is
    /// skipped instead of dropping the whole state.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeTabId = try? c.decodeIfPresent(Int.self, forKey: .activeTabId)
        rows = (try c.decode([Lenient<TabRow>].self, forKey: .rows)).compactMap(\.value)
        devices = ((try? c.decode([Lenient<ChromeDevice>].self, forKey: .devices)) ?? []).compactMap(\.value)
        allRouted = try? c.decodeIfPresent(Bool.self, forKey: .allRouted)
    }
}

struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public struct TabLevel: Codable, Equatable, Sendable { public var rms: Double; public var peak: Double }
public struct LevelsMessage: Codable, Equatable, Sendable { public var type = "levels"; public var levels: [String: TabLevel] }
public struct HelloMessage: Codable, Equatable, Sendable { public var type = "hello"; public var version: String; public var extensionId: String }
public struct MetersMessage: Codable, Equatable, Sendable {
    public var type = "meters"; public var on: Bool
    public init(on: Bool) { self.on = on }
}

/// App → extension request. Only the fields its `type` uses are set.
public struct BridgeRequest: Codable, Equatable, Sendable {
    public var id: Int
    public var type: String
    public var tabId: Int?
    public var label: String?
    public var percent: Int?
    public var on: Bool?
    public init(id: Int, type: String, tabId: Int? = nil, label: String? = nil, percent: Int? = nil, on: Bool? = nil) {
        self.id = id; self.type = type; self.tabId = tabId; self.label = label; self.percent = percent; self.on = on
    }
}

public struct BridgeResponse: Codable, Sendable {
    public var id: Int
    public var ok: Bool
    public var code: String?
    public var error: String?
}
