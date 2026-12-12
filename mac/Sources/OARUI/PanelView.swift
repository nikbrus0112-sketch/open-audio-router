import AppKit
import SwiftUI

/// The menu bar panel: system output, Chrome tabs (from the extension), apps.
public struct PanelView: View {
    public let state: PanelState
    public let actions: PanelActions
    public static let width: CGFloat = 340
    /// The whole panel stays within 560 pt; the tab and app lists scroll inside it.
    public static let maxHeight: CGFloat = 560

    public init(state: PanelState, actions: PanelActions = PanelActions()) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            outputSection
            // Output section, footer and padding take ~145 pt of the 560.
            CappedScroll(maxHeight: Self.maxHeight - 145) {
                VStack(alignment: .leading, spacing: 10) {
                    chromeSection
                    appsSection
                }
            }
            if let m = state.message {
                Text(m).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: Self.width)
    }

    // MARK: Output

    var outputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Output")
            Card {
                HStack(spacing: 10) {
                    Image(systemName: "hifispeaker.fill").foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
                    Picker("System output", selection: Binding(get: { state.systemOutputUID }, set: { actions.setSystemOutput($0) })) {
                        if !state.outputs.contains(where: { $0.uid == state.systemOutputUID }) { Text("No output").tag(state.systemOutputUID) }
                        ForEach(state.outputs) { o in Text(o.name).tag(o.uid) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
    }

    // MARK: Chrome tabs

    var chromeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Chrome tabs")
            Card {
                if !state.chromeConnected {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chrome isn’t connected").font(.system(size: 13))
                            Text("Install the bridge, then reload the extension.").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button("Install") { actions.installChrome() }.controlSize(.small)
                            .accessibilityLabel("Install Chrome connection")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                } else if state.chromeTabs.isEmpty {
                    emptyRow("No tabs are playing", symbol: "globe")
                } else {
                    ForEach(Array(state.chromeTabs.enumerated()), id: \.element.id) { i, tab in
                        if i > 0 { Divider().padding(.leading, 42) }
                        TabRowView(tab: tab, devices: state.chromeDevices, showMeters: state.showMeters, actions: actions)
                    }
                }
            }
        }
    }

    // MARK: Apps

    var appsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Apps")
            Card {
                if state.apps.isEmpty {
                    emptyRow("No apps are playing", symbol: "speaker.slash")
                } else {
                    ForEach(Array(state.apps.enumerated()), id: \.element.id) { i, app in
                        if i > 0 { Divider().padding(.leading, 42) }
                        AppRowView(app: app, outputs: state.outputs, showMeters: state.showMeters, actions: actions)
                    }
                }
            }
        }
    }

    func emptyRow(_ text: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.tertiary).frame(width: 22).accessibilityHidden(true)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    var footer: some View {
        HStack {
            Button("Settings…") { actions.openSettings() }.buttonStyle(.borderless).accessibilityLabel("Settings")
            Spacer()
            Button("Quit") { actions.quit() }.buttonStyle(.borderless).accessibilityLabel("Quit Open Audio Router")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
    }
}

/// One Chrome tab: title, device menu, volume (captured tabs) or Open tab + hint.
struct TabRowView: View {
    let tab: PanelState.ChromeTab
    let devices: [String]
    let showMeters: Bool
    let actions: PanelActions
    @State private var percent: Double = 100

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tab.mode == "captured" ? "waveform.circle.fill" : "globe")
                .font(.system(size: 17)).foregroundStyle(tab.mode == "captured" ? Color.accentColor : .secondary)
                .frame(width: 22, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.title).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                        Text(tab.host ?? "This page can’t be routed").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if tab.audible && tab.mode != "captured" && showMeters { PlayingBars() }
                }
                if tab.mode != "unroutable" {
                    DeviceMenu(current: tab.label, missing: tab.missing, choices: devices.map { ($0, $0) },
                               accessibility: "Output for \(tab.title)") { actions.setTabDevice(tab, $0) }
                }
                if tab.canBoost {
                    VolumeRow(percent: $percent, current: tab.percent, accessibility: "Volume for \(tab.title)") { actions.setTabVolume(tab, $0) }
                    if showMeters, let l = tab.level { MeterBar(level: l) }
                } else if tab.mode != "unroutable" {
                    HStack(spacing: 6) {
                        Text("⌥⇧R in Chrome to boost").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button("Open tab") { actions.openTab(tab) }.controlSize(.mini)
                            .accessibilityLabel("Open \(tab.title) in Chrome")
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .onAppear { percent = Double(tab.percent) }
        .onChange(of: tab.percent) { _, p in percent = Double(p) }
    }
}

/// One app: icon, name, device menu, 0–300% volume, meter. Browsers are per-tab unless opted in.
struct AppRowView: View {
    let app: PanelState.App
    let outputs: [PanelState.Output]
    let showMeters: Bool
    let actions: PanelActions
    @State private var percent: Double = 100

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AppIcon(bundleID: app.bundleID)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(app.name).font(.system(size: 13)).lineLimit(1)
                    if !app.playing { Text("Paused").font(.system(size: 10)).foregroundStyle(.tertiary) }
                    Spacer(minLength: 4)
                }
                if app.guarded {
                    HStack(spacing: 6) {
                        Text("Per-tab (Chrome extension)").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Menu {
                            Button("Route all of \(app.name)…") { actions.routeAllBrowser(app.bundleID, true) }
                        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("More options for \(app.name)") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("More options for \(app.name)")
                    }
                } else {
                    DeviceMenu(current: app.deviceUID, missing: app.route == "deviceMissing",
                               missingName: app.deviceName, choices: outputs.map { ($0.uid, $0.name) },
                               accessibility: "Output for \(app.name)") { actions.setAppDevice(app.bundleID, $0) }
                    if app.route == "deviceMissing" {
                        Text("\(app.deviceName.isEmpty ? "Device" : app.deviceName) isn’t connected; playing on the system output")
                            .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    VolumeRow(percent: $percent, current: app.percent, accessibility: "Volume for \(app.name)") { actions.setAppVolume(app.bundleID, $0) }
                    if showMeters, let l = app.level { MeterBar(level: l) }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .onAppear { percent = Double(app.percent) }
        .onChange(of: app.percent) { _, p in percent = Double(p) }
    }
}

/// Device popup: "System default" plus each choice. `current` "" = system default; a
/// remembered device that isn't connected stays listed as "(not connected)".
struct DeviceMenu: View {
    let current: String
    var missing = false
    var missingName = ""
    let choices: [(id: String, name: String)]
    let accessibility: String
    let pick: (String) -> Void

    var body: some View {
        Picker(accessibility, selection: Binding(get: { current }, set: { pick($0) })) {
            Text("System default").tag("")
            Divider()
            ForEach(choices, id: \.id) { c in Text(c.name).tag(c.id) }
            if !current.isEmpty && !choices.contains(where: { $0.id == current }) {
                Text((missingName.isEmpty ? current : missingName) + " (not connected)").tag(current)
            }
        }
        .labelsHidden()
        .accessibilityLabel(accessibility)
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
        .tint(missing ? .orange : nil)
    }
}

struct VolumeRow: View {
    @Binding var percent: Double
    let current: Int                 // the saved value; changes from elsewhere aren't echoed back
    let accessibility: String
    let commit: (Int) -> Void
    @State private var dragging = false
    @State private var committed: Int?
    @State private var pending: DispatchWorkItem?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: $percent, in: 0...300) { editing in
                dragging = editing
                percent = (percent / 5).rounded() * 5
                if !editing { send() }
            }
            .controlSize(.mini)
            .accessibilityLabel(accessibility)
            .accessibilityValue("\(Int(percent)) percent")
            PercentText(percent: Int(percent))
        }
        // Arrow keys and VoiceOver increments change the value without editing callbacks.
        .onChange(of: percent) { _, p in
            guard !dragging, Int(p) != current, Int(p) != committed else { return }
            pending?.cancel()
            let w = DispatchWorkItem { send() }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
    }

    private func send() {
        pending?.cancel()
        let p = Int(percent)
        guard p != current || committed != nil && p != committed else { return }
        committed = p
        commit(p)
    }
}
