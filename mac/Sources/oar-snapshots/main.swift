import AppKit
import OARUI
import SwiftUI

// Renders registered views from mac/Fixtures/<view>-<state>.json into
// mac/build/screens/<view>-<state>-{light,dark}.png. Uses NSHostingView rather than
// ImageRenderer: ImageRenderer draws AppKit-backed controls (buttons, menus, sliders)
// as placeholder boxes on macOS.

struct Entry {
    let view: String
    let width: CGFloat
    let maxHeight: CGFloat
    let make: (Data) throws -> AnyView
}

let registry: [Entry] = [
    Entry(view: "panel", width: PanelView.width, maxHeight: PanelView.maxHeight) { data in
        AnyView(PanelView(state: try JSONDecoder().decode(PanelState.self, from: data)))
    },
    Entry(view: "settings", width: SettingsView.size.width, maxHeight: SettingsView.size.height) { data in
        AnyView(SettingsView(state: try JSONDecoder().decode(SettingsState.self, from: data)))
    },
]

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let fixtures = root.appendingPathComponent("Fixtures")
let out = root.appendingPathComponent("build/screens")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
NSApp.finishLaunching()
// What VoiceOver sets on the app; SwiftUI then builds accessibility elements for its own views.
NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))

@MainActor
func render(_ view: AnyView, width: CGFloat, maxHeight: CGFloat, dark: Bool) throws -> (Data, NSSize) {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    let content = view
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: AnyView(content))
    host.appearance = appearance
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = host
    for _ in 0..<4 { // preference-driven sizes (the capped scroll list) settle over a few passes
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    let fit = host.fittingSize
    let size = NSSize(width: fit.width, height: min(fit.height, maxHeight))
    window.setContentSize(size)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    appearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
    // SwiftUI builds its accessibility tree only for windows that are on screen; park it off-screen.
    window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
    window.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    _ = unlabeledControls(host)   // first pass wakes SwiftUI's accessibility tree
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    debugPass = true
    unlabeled = unlabeledControls(host)
    debugPass = false
    window.orderOut(nil)
    return (rep.representation(using: .png, properties: [:])!, NSSize(width: fit.width, height: fit.height))
}

/// Controls (buttons, menus, sliders, toggles) in the accessibility tree without a label or title.
@MainActor var unlabeled: [String] = []
@MainActor var controlCount = 0
@MainActor var debugPass = false
@MainActor
func unlabeledControls(_ root: NSView) -> [String] {
    let controlRoles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXSlider", "AXCheckBox", "AXRadioButton"]
    var out: [String] = []
    var counted = 0
    var seen = Set<ObjectIdentifier>()
    let debug = ProcessInfo.processInfo.environment["OAR_A11Y_DEBUG"] != nil && debugPass
    // SwiftUI's own nodes answer only the attribute API (and may return attributed strings).
    func attr(_ o: NSObject, _ a: String) -> Any? { o.accessibilityAttributeValue(NSAccessibility.Attribute(rawValue: a)) }
    func text(_ o: NSObject, _ a: String) -> String {
        let v = attr(o, a)
        return (v as? String) ?? (v as? NSAttributedString)?.string ?? ""
    }
    func walk(_ el: Any, depth: Int) {
        guard depth < 40, let o = el as? NSObject, seen.insert(ObjectIdentifier(o)).inserted else { return }
        if (attr(o, "AXHidden") as? Bool) == true { return }
        let role = text(o, "AXRole")
        let label = text(o, "AXDescription"), title = text(o, "AXTitle")
        if debug { print(String(repeating: " ", count: depth), role, "|", label, "|", title) }
        if controlRoles.contains(role) {
            counted += 1
            if label.isEmpty && title.isEmpty { out.append(role) }
        }
        for c in (attr(o, "AXChildren") as? [Any]) ?? [] { walk(c, depth: depth + 1) }
    }
    walk(root, depth: 0)
    // SwiftUI creates elements for its own controls lazily; hit-testing a grid finds the rest.
    if let w = root.window {
        for y in stride(from: 1.0, to: root.bounds.height, by: 3) {
            for x in stride(from: 1.0, to: root.bounds.width, by: 3) {
                let p = w.convertPoint(toScreen: root.convert(NSPoint(x: x, y: y), to: nil))
                if let hit = w.accessibilityHitTest(p) { walk(hit, depth: 1) }
            }
        }
    }
    controlCount = counted
    return out
}

/// SwiftUI-drawn controls only get accessibility elements once an assistive client
/// (VoiceOver) is attached, so the rendered-tree walk above sees just the AppKit-backed
/// ones. This walks the view source instead: every Button/Slider/Toggle/Picker/Menu/Stepper
/// in OARUI needs a literal title or an `.accessibilityLabel` before its statement ends.
func sourceControlsWithoutLabels() throws -> (checked: Int, missing: [String]) {
    let dir = root.appendingPathComponent("Sources/OARUI")
    let ctor = try NSRegularExpression(pattern: #"\b(Button|Slider|Toggle|Picker|Menu|Stepper)\s*(\(|\{)"#)
    var checked = 0, missing: [String] = []
    for f in try FileManager.default.contentsOfDirectory(atPath: dir.path).filter({ $0.hasSuffix(".swift") }).sorted() {
        let lines = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8).components(separatedBy: "\n")
        for (i, l) in lines.enumerated() {
            let code = l.components(separatedBy: "//")[0]
            guard let m = ctor.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
                  !code.contains("struct ") else { continue }
            checked += 1
            let after = String(code[Range(m.range, in: code)!.upperBound...])
            if after.trimmingCharacters(in: .whitespaces).hasPrefix("\"") { continue } // Button("Title") …
            // Look ahead to the end of the modifier chain for an accessibility label.
            var j = i, depth = 0, found = false
            repeat {
                let t = lines[j]
                if t.contains(".accessibilityLabel(") { found = true; break }
                depth += t.filter { "({".contains($0) }.count - t.filter { ")}".contains($0) }.count
                j += 1
            } while j < lines.count && (depth > 0 || lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("."))
            if !found { missing.append("\(f):\(i + 1) \(code.trimmingCharacters(in: .whitespaces))") }
        }
    }
    return (checked, missing)
}

var failures: [String] = []
var warnings: [String] = []

/// The panel's meters follow WindowVisibility; check it sees a window ordered in and out.
/// Uses a 2×2 transparent window in the screen corner, so nothing visible flashes.
@MainActor func windowVisibilityWorks() -> (Bool, [Bool]) {
    var seen: [Bool] = []
    let host = NSHostingView(rootView: Color.clear.frame(width: 2, height: 2).background(WindowVisibility { _, v in seen.append(v) }))
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2), styleMask: [.borderless], backing: .buffered, defer: false)
    w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true; w.level = .floating
    w.contentView = host
    func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
    w.orderFrontRegardless(); spin()
    let shown = seen.last == true
    w.orderOut(nil); spin()
    return (shown && seen.last == false, seen)
}
var count = 0
let (visOK, visSeen) = MainActor.assumeIsolated { windowVisibilityWorks() }
print("window visibility: \(visOK ? "ok" : "BROKEN") \(visSeen)")
if !visOK { failures.append("WindowVisibility didn't report a window ordered in and out: \(visSeen)") }
let lint = try sourceControlsWithoutLabels()
print("source walk: \(lint.checked) controls in Sources/OARUI, \(lint.missing.count) without a label")
for m in lint.missing { failures.append("control without an accessibility label: \(m)") }
let files = (try FileManager.default.contentsOfDirectory(atPath: fixtures.path)).filter { $0.hasSuffix(".json") }.sorted()
for entry in registry {
    let mine = files.filter { $0.hasPrefix(entry.view + "-") }
    if mine.isEmpty { failures.append("\(entry.view): no fixtures") }
    for file in mine {
        let state = String(file.dropFirst(entry.view.count + 1).dropLast(5))
        let data = try Data(contentsOf: fixtures.appendingPathComponent(file))
        let view = try entry.make(data)
        for dark in [false, true] {
            let (png, fit) = try MainActor.assumeIsolated { try render(view, width: entry.width, maxHeight: entry.maxHeight, dark: dark) }
            let name = "\(entry.view)-\(state)-\(dark ? "dark" : "light").png"
            if fit.height > entry.maxHeight + 0.5 { failures.append("\(name): \(Int(fit.height)) pt tall, over the \(Int(entry.maxHeight)) pt limit") }
            let missing = MainActor.assumeIsolated { unlabeled }
            // AppKit controls SwiftUI hosts (form switches, menus) carry their label on SwiftUI's own
            // node, which exists only while an assistive client is attached; without one we can't tell
            // a real gap from that, so these are reported, and the source walk is the gate.
            if !missing.isEmpty { warnings.append("\(name): \(missing.count) AppKit-hosted control(s) without their own AX label: \(missing)") }
            if fit.width > entry.width + 0.5 { failures.append("\(name): width \(fit.width) > \(entry.width)") }
            if fit.height < 1 { failures.append("\(name): zero height") }
            try png.write(to: out.appendingPathComponent(name))
            print("wrote \(name) \(Int(fit.width))×\(Int(min(fit.height, entry.maxHeight))) (rendered tree: \(MainActor.assumeIsolated { controlCount }) AppKit-hosted controls)")
            count += 1
        }
    }
}
warnings.forEach { print("note: \($0)") }
if failures.isEmpty { print("\(count) snapshots in build/screens\nSNAPSHOTS PASS") }
else { failures.forEach { print("FAIL \($0)") }; exit(1) }
