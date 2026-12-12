import AppKit
import SwiftUI

/// Section title in the Control Center style.
struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A rounded group, like a Control Center module.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// Thin level bar, 0...1.
struct MeterBar: View {
    let level: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(level > 0.9 ? Color.orange : Color.green)
                    .frame(width: max(0, min(1, level)) * g.size.width)
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue("\(Int((level * 100).rounded())) percent")
    }
}

/// "Playing" indicator for tabs whose level we can't measure (not captured).
struct PlayingBars: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach([5.0, 9.0, 6.0], id: \.self) { h in
                RoundedRectangle(cornerRadius: 1).fill(Color.accentColor).frame(width: 2.5, height: h)
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("Playing")
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        Image(nsImage: Self.icon(bundleID)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
    }

    static func icon(_ bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        // Command-line tools and apps that aren't installed here.
        return NSImage(systemSymbolName: bundleID.contains(".") ? "app.dashed" : "terminal", accessibilityDescription: nil) ?? NSImage()
    }
}

/// Caps a scrolling list at `maxHeight`, otherwise as tall as its content.
struct CappedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            content.background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        }
        .scrollIndicators(height > maxHeight ? .automatic : .never)
        .frame(height: height == 0 ? nil : min(height, maxHeight))
        // Fade the bottom edge when there's more below, so the cut reads as "scroll".
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, height > maxHeight ? .black.opacity(0) : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
            }
        }
        .onPreferenceChange(HeightKey.self) { height = $0 }
    }
}

struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Percent label with fixed width so sliders line up.
struct PercentText: View {
    let percent: Int
    var body: some View {
        Text("\(percent)%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            .frame(width: 36, alignment: .trailing)
            .accessibilityHidden(true)
    }
}
