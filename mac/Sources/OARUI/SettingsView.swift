import SwiftUI

/// System Settings-style window: a sidebar of panes and a grouped form.
public struct SettingsView: View {
    public let state: SettingsState
    public let actions: SettingsActions
    public static let size = CGSize(width: 680, height: 520)
    public static let repoURL = URL(string: "https://github.com/nikbrus0112-sketch/open-audio-router")!

    public init(state: SettingsState, actions: SettingsActions = SettingsActions()) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(state.pane.title).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 20).padding(.top, 16)
                Form { pane }.formStyle(.grouped)
                if let m = state.message {
                    Text(m).font(.system(size: 11)).foregroundStyle(.orange).padding(.horizontal, 20).padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsState.Pane.allCases) { p in
                Button { actions.selectPane(p) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: p.symbol).frame(width: 18).foregroundStyle(p == state.pane ? Color.white : Color.accentColor)
                        Text(p.title).foregroundStyle(p == state.pane ? Color.white : Color.primary)
                        Spacer()
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p == state.pane ? Color.accentColor : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p.title)
                .accessibilityAddTraits(p == state.pane ? .isSelected : [])
            }
            Spacer()
        }
        .padding(10)
        .frame(width: 170)
        .background(Color.primary.opacity(0.03))
    }

    @ViewBuilder var pane: some View {
        switch state.pane {
        case .apps: appsPane
        case .devices: devicesPane
        case .chrome: chromePane
        case .general: generalPane
        case .about: aboutPane
        }
    }

    // MARK: Apps

    @ViewBuilder var appsPane: some View {
        Section {
            if state.rules.isEmpty {
                Text("No saved apps yet. Pick a device for an app in the menu bar panel and it’s remembered here.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(state.rules) { r in
                HStack(spacing: 8) {
                    AppIcon(bundleID: r.bundleID)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.name).lineLimit(1)
                        Text(r.percent == 100 ? r.bundleID : "\(r.bundleID) · \(r.percent)%")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Picker("Output for \(r.name)", selection: Binding(get: { r.deviceUID }, set: { actions.setRuleDevice(r.bundleID, $0) })) {
                        Text("System default").tag("")
                        ForEach(state.devices) { d in Text(d.name).tag(d.uid) }
                        if !r.connected && !r.deviceUID.isEmpty { Text("\(r.deviceName) (not connected)").tag(r.deviceUID) }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Output for \(r.name)")
                    .fixedSize()
                    Button("Forget") { actions.forget(r.bundleID) }
                        .accessibilityLabel("Forget \(r.name)")
                }
            }
        } footer: {
            HStack {
                Text("Apps are routed whenever they play, even after a restart.").foregroundStyle(.secondary)
                Spacer()
                if let u = state.undoName { Button(u) { actions.undo() }.accessibilityLabel(u) }
            }
            .font(.system(size: 11))
        }
    }

    // MARK: Devices

    @ViewBuilder var devicesPane: some View {
        Section {
            ForEach(state.devices) { d in
                HStack(spacing: 8) {
                    Image(systemName: Self.deviceSymbol(d)).frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name).lineLimit(1)
                        Text(d.isDefault ? "System output · \(d.transport)" : d.transport).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state.testingUID == d.uid ? "Playing…" : "Test") { actions.testDevice(d.uid) }
                        .disabled(state.testingUID == d.uid)
                        .accessibilityLabel("Play a test tone on \(d.name)")
                }
            }
        } footer: {
            Text("Test plays a short tone through that device only.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    static func deviceSymbol(_ d: SettingsState.Device) -> String {
        switch d.transport {
        case "bluetooth", "bluetoothle": return "headphones"
        case "usb": return "cable.connector"
        case "virtual": return "waveform"
        case "hdmi", "displayport": return "display"
        case "airplay": return "airplayaudio"
        default: return "hifispeaker"
        }
    }

    // MARK: Chrome

    @ViewBuilder var chromePane: some View {
        Section {
            LabeledContent("Extension ID") { Text(state.extensionID).font(.system(size: 11).monospaced()).textSelection(.enabled) }
            if state.browsers.isEmpty {
                Text("No Chromium browser found. Open Chrome once, then come back.").foregroundStyle(.secondary)
            }
            ForEach(state.browsers) { b in
                HStack(spacing: 8) {
                    Circle().fill(b.connected ? Color.green : b.state == "installed" ? Color.secondary.opacity(0.5) : Color.orange)
                        .frame(width: 8, height: 8).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.name)
                        Text(b.connected ? "Connected" : b.state == "installed" ? "Ready: reload the extension if it doesn’t connect"
                             : b.state == "outdated" ? "Needs repair" : "Not set up")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Spacer()
                Button(state.browsers.contains { $0.state != "installed" } ? "Install" : "Repair") { actions.installChrome() }
                    .accessibilityLabel("Install or repair the Chrome connection")
            }
        } header: { Text("Connection") }
        Section {
            ForEach(state.browsers.filter { $0.state != "notInstalled" || $0.routeAll }) { b in
                Toggle("Route all of \(b.name)", isOn: Binding(get: { b.routeAll }, set: { actions.setRouteAll(b.bundleID, $0) }))
                    .accessibilityLabel("Route all of \(b.name)")
            }
        } header: { Text("Whole-browser routing") } footer: {
            Text("Routes every tab of that browser to one device and overrides the extension’s per-tab choices. Leave it off unless you don’t use the extension.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: General

    @ViewBuilder var generalPane: some View {
        Section {
            Toggle("Open at login", isOn: Binding(get: { state.openAtLogin }, set: { actions.setOpenAtLogin($0) }))
                .accessibilityLabel("Open at login")
            if state.loginNeedsApproval {
                Text("Approve Open Audio Router in System Settings → General → Login Items.").font(.system(size: 11)).foregroundStyle(.orange)
            }
            Toggle("Show level meters", isOn: Binding(get: { state.showMeters }, set: { actions.setShowMeters($0) }))
                .accessibilityLabel("Show level meters")
        }
    }

    // MARK: About

    @ViewBuilder var aboutPane: some View {
        Section {
            LabeledContent("Version") { Text(state.version) }
            LabeledContent("Source") {
                Button("GitHub") { actions.openURL(Self.repoURL) }.buttonStyle(.link).accessibilityLabel("Open the GitHub page")
            }
            LabeledContent("License") { Text("MIT") }
        }
        Section {
            Text("Open Audio Router works entirely on this Mac. It has no accounts, no analytics and makes no network connections. Audio it routes is never recorded or stored.")
                .fixedSize(horizontal: false, vertical: true)
        } header: { Text("Privacy") }
    }
}
