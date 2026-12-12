import AppKit
import OARAudio
import OARBridge
import OARCore
import OARUI
import ServiceManagement
import SwiftUI

/// The Settings window: builds SettingsState from live state and carries out its actions.
/// Hosted in a plain NSWindow so the panel, the Install button and `oarctl settings open` can all show it.
final class SettingsController: ObservableObject {
    @Published private(set) var state = SettingsState()
    weak var app: AppDelegate?
    private var window: NSWindow?
    private var model: SettingsModel?
    private let tone = TestTone()
    private var pane: SettingsState.Pane = .apps
    private var testingUID: String?
    private var message: String?

    var hostPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/oar-native-host").path }
    var isOpen: Bool { window?.isVisible == true }

    func show(_ pane: SettingsState.Pane? = nil) {
        if let pane { self.pane = pane }
        rebuild()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size), styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Open Audio Router Settings"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsHost(controller: self))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func rebuild() {
        guard let app, let manager = app.manager else { return }
        if model == nil { model = SettingsModel(rules: manager) }
        let devices = app.devices!
        let connected = Set(app.bridge.browsers.values.map { $0.bundleID.lowercased() })
        let routeAll = Set(app.settings.routeAllBrowsers.map { $0.lowercased() })
        let login = SMAppService.mainApp.status
        let next = SettingsState(
            pane: pane,
            rules: model!.sortedRules.map { r in
                SettingsState.Rule(bundleID: r.bundleID, name: Self.appName(r.bundleID, app.processes.app(r.bundleID)?.name),
                                   deviceUID: r.deviceUID, deviceName: r.deviceName,
                                   connected: devices.device(uid: r.deviceUID) != nil, percent: r.percent)
            },
            undoName: model!.forgotten.last.map { "Undo Forget \(Self.appName($0.bundleID, nil))" },
            devices: devices.devices.map { .init(uid: $0.uid, name: $0.name, transport: $0.transport, isDefault: $0.isDefault) },
            testingUID: testingUID,
            extensionID: ChromeInstaller.extensionID, hostPath: hostPath,
            browsers: ChromeInstaller.scan(home: FileManager.default.homeDirectoryForCurrentUser, hostPath: hostPath).map { f in
                .init(bundleID: f.browser.bundleID, name: f.browser.name, state: f.state.rawValue,
                      connected: connected.contains(f.browser.bundleID.lowercased()), routeAll: routeAll.contains(f.browser.bundleID.lowercased()))
            },
            openAtLogin: login == .enabled || login == .requiresApproval, loginNeedsApproval: login == .requiresApproval,
            showMeters: app.settings.showMeters, version: appVersion, message: message)
        if next != state { state = next }
    }

    static func appName(_ bundleID: String, _ running: String?) -> String {
        if let running { return running }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    private func run(_ f: () throws -> Void) {
        do { try f(); message = nil } catch { message = "\(error)" }
        rebuild()
    }

    /// Plays the 0.8 s test tone on one device (also `oarctl test-tone`).
    func testTone(_ uid: String) throws {
        guard let app, let d = app.devices.device(uid: uid), !uid.isEmpty else { throw ControlError("no output device \(uid)") }
        try tone.play(deviceID: d.id)
        testingUID = uid
        rebuild()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            if self?.testingUID == uid { self?.testingUID = nil; self?.rebuild() }
        }
    }

    func installChrome() throws -> [URL] {
        try ChromeInstaller.install(home: FileManager.default.homeDirectoryForCurrentUser, hostPath: hostPath)
    }

    var actions: SettingsActions {
        var a = SettingsActions()
        a.selectPane = { [weak self] p in self?.pane = p; self?.rebuild() }
        a.setRuleDevice = { [weak self] bundle, uid in
            self?.run { try self?.model?.setDevice(bundle, uid: uid, name: self?.app?.devices.device(uid: uid)?.name ?? "") }
        }
        a.forget = { [weak self] bundle in self?.run { try self?.model?.forget(bundle) } }
        a.undo = { [weak self] in self?.run { try self?.model?.undo() } }
        a.testDevice = { [weak self] uid in self?.run { try self?.testTone(uid) } }
        a.installChrome = { [weak self] in
            self?.run {
                let n = try self?.installChrome().count ?? 0
                if n == 0 { throw ControlError("No Chromium browser folders found. Open Chrome once, then try again.") }
            }
        }
        a.setRouteAll = { [weak self] bundle, on in self?.run { try self?.app?.setRouteAll(bundle, on) } }
        a.setOpenAtLogin = { [weak self] on in
            self?.run { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        }
        a.setShowMeters = { [weak self] on in
            self?.run {
                guard let app = self?.app else { return }
                app.settings.showMeters = on
                try app.settings.save()
                app.panel.rebuild()
            }
        }
        a.openURL = { NSWorkspace.shared.open($0) }
        return a
    }
}

struct SettingsHost: View {
    @ObservedObject var controller: SettingsController
    var body: some View { SettingsView(state: controller.state, actions: controller.actions) }
}
