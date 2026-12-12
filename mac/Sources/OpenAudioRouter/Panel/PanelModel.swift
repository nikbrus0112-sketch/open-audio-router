import AppKit
import OARAudio
import OARBridge
import OARCore
import OARUI
import SwiftUI

/// Builds the panel's view model from live state and carries out its actions.
/// The views themselves live in OARUI so the snapshot tool can render them from fixtures.
final class PanelModel: ObservableObject {
    @Published private(set) var state = PanelState()
    weak var app: AppDelegate?
    private var message: String?
    /// The menu bar panel is on screen: meters tick at 20 Hz and the extension streams levels.
    private(set) var visible = false
    weak var window: NSWindow?
    private var meterTimer: Timer?
    private var rebuildPending = false
    private var lastRebuild = Date.distantPast

    func setVisible(_ v: Bool) {
        guard v != visible, let app else { return }
        visible = v
        let meters = v && app.settings.showMeters
        app.bridge.setMeters(meters)
        meterTimer?.invalidate()
        meterTimer = nil
        if meters {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.rebuild() }
            RunLoop.main.add(t, forMode: .common) // keeps ticking while a menu is tracking
            meterTimer = t
        }
        rebuild()
    }

    /// Coalesces bursts (Chrome pushes, process churn) to at most ~10 rebuilds a second.
    /// While the meter timer runs it already rebuilds at 20 Hz.
    func scheduleRebuild() {
        guard meterTimer == nil, !rebuildPending else { return }
        rebuildPending = true
        let wait = max(0, 0.1 - Date().timeIntervalSince(lastRebuild))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.rebuildPending = false
            self?.rebuild()
        }
    }

    func rebuild() {
        guard let app, let manager = app.manager else { return }
        lastRebuild = Date()
        let devices = app.devices!, processes = app.processes!, bridge = app.bridge
        let rules = manager.store.rules
        let bar = { (peak: Double) -> Double in Meter.toBar(Meter.toDbfs(peak)) }

        let apps: [PanelState.App] = processes.apps
            .filter { $0.playing || rules[$0.bundleID] != nil || ChromeGuard.isGuardedBrowser($0.bundleID) }
            .map { a in
                let rule = rules[a.bundleID]
                let uid = rule?.deviceUID ?? ""
                let route = manager.routes[a.bundleID]
                return PanelState.App(bundleID: a.bundleID, name: a.name, playing: a.playing,
                                      route: manager.status(a.bundleID).rawValue, deviceUID: uid,
                                      deviceName: devices.device(uid: uid)?.name ?? rule?.deviceName ?? "",
                                      percent: rule?.percent ?? Volume.defaultPercent,
                                      level: route.map { bar(Double($0.level.peak)) })
            }
        let tabs: [PanelState.ChromeTab] = bridge.tabs.map { t in
            let r = t.row
            let lv = bridge.browsers[t.browser]?.levels[String(r.tabId)]
            return PanelState.ChromeTab(browser: t.browser, tabId: r.tabId, title: r.title, host: r.host, mode: r.mode,
                                        label: r.label, missing: r.missing, percent: r.percent, canBoost: r.canBoost,
                                        audible: r.audible, isActive: r.isActive, level: lv.map { bar($0.peak) })
        }
        let next = PanelState(outputs: devices.devices.map { .init(uid: $0.uid, name: $0.name) },
                              systemOutputUID: devices.defaultDevice?.uid ?? "",
                              chromeConnected: bridge.connected, chromeDevices: bridge.allDevices,
                              chromeTabs: tabs, apps: apps, showMeters: app.settings.showMeters, message: message)
        if next != state { state = next }
    }

    private func report(_ error: Error?) {
        message = error.map { "\($0)" }
        rebuild()
    }

    private func reply(_ r: Result<Any?, Error>) {
        DispatchQueue.main.async { if case .failure(let e) = r { self.report(e) } else { self.report(nil) } }
    }

    var actions: PanelActions {
        var a = PanelActions()
        a.setSystemOutput = { [weak self] uid in
            do { try self?.app?.devices.setDefaultOutput(uid: uid); self?.report(nil) } catch { self?.report(error) }
        }
        a.setTabDevice = { [weak self] tab, label in
            let type = tab.mode == "captured" ? "setForceDevice" : "setSiteDevice"
            self?.app?.bridge.request(tab.browser, ["type": type, "tabId": tab.tabId, "label": label]) { self?.reply($0) }
        }
        a.setTabVolume = { [weak self] tab, p in
            self?.app?.bridge.request(tab.browser, ["type": "setVolume", "tabId": tab.tabId, "percent": p]) { self?.reply($0) }
        }
        a.openTab = { [weak self] tab in
            self?.app?.bridge.request(tab.browser, ["type": "activateTab", "tabId": tab.tabId]) { self?.reply($0) }
        }
        a.setAppDevice = { [weak self] bundle, uid in self?.setRule(bundle, uid: uid, percent: nil) }
        a.setAppVolume = { [weak self] bundle, p in self?.setRule(bundle, uid: nil, percent: p) }
        a.routeAllBrowser = { [weak self] bundle, on in
            do { try self?.app?.setRouteAll(bundle, on); self?.report(nil) } catch { self?.report(error) }
        }
        a.installChrome = { [weak self] in self?.app?.openSettings() }
        a.openSettings = { [weak self] in self?.app?.openSettings() }
        a.quit = { NSApp.terminate(nil) }
        return a
    }

    /// Device "" = system default. System default at 100% needs no rule at all.
    private func setRule(_ bundle: String, uid: String?, percent: Int?) {
        guard let app, let manager = app.manager else { return }
        let old = manager.store.rules[bundle]
        let uid = uid ?? old?.deviceUID ?? ""
        let percent = percent ?? old?.percent ?? Volume.defaultPercent
        do {
            if uid.isEmpty && percent == Volume.defaultPercent {
                if old != nil { try manager.deleteRule(bundle) }
            } else {
                try manager.setRule(AppRule(bundleID: bundle, deviceUID: uid, deviceName: app.devices.device(uid: uid)?.name ?? old?.deviceName ?? "", percent: percent))
            }
            report(nil)
        } catch { report(error) }
    }
}

/// Observes the model so the menu bar panel redraws when state changes.
struct PanelHost: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        PanelView(state: model.state, actions: model.actions)
            .background(WindowVisibility { window, visible in
                model.window = window
                model.setVisible(visible)
            })
    }
}

