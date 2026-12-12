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
    Entry(view: "menu", width: 340, maxHeight: 560) { _ in AnyView(PlaceholderPanel()) },
]

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let fixtures = root.appendingPathComponent("Fixtures")
let out = root.appendingPathComponent("build/screens")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

@MainActor
func render(_ view: AnyView, width: CGFloat, maxHeight: CGFloat, dark: Bool) throws -> (Data, NSSize) {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    let content = view
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: AnyView(content))
    host.appearance = appearance
    let fit = host.fittingSize
    let size = NSSize(width: fit.width, height: min(fit.height, maxHeight))
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    appearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
    return (rep.representation(using: .png, properties: [:])!, fit)
}

var failures: [String] = []
var count = 0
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
            if fit.width > entry.width + 0.5 { failures.append("\(name): width \(fit.width) > \(entry.width)") }
            if fit.height < 1 { failures.append("\(name): zero height") }
            try png.write(to: out.appendingPathComponent(name))
            print("wrote \(name) \(Int(fit.width))×\(Int(min(fit.height, entry.maxHeight)))")
            count += 1
        }
    }
}
if failures.isEmpty { print("\(count) snapshots in build/screens\nSNAPSHOTS PASS") }
else { failures.forEach { print("FAIL \($0)") }; exit(1) }
