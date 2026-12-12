import AppKit
import SwiftUI

public struct PlaceholderPanel: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open Audio Router").font(.headline)
            Text("Routing controls arrive in the next update.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Button("Quit Open Audio Router") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
    }
}
